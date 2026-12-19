extends Node
## Renders high-res transparent studio PNG thumbnails for every bike in res://progression/bikes.json
## directly from Veloscape's real 3D garage_v14 GLB models into res://assets/ui/shop/bikes/<id>.png.

const GaragePair := preload("res://scripts/garage_pair.gd")

class _Host extends RefCounted:
	var KIT_COLOURS: Dictionary = Rider.KIT_COLOURS
	var JERSEYS: Dictionary = Rider.JERSEYS
	var SKINS: Dictionary = Rider.SKINS
	var LENSES: Dictionary = Rider.LENSES
	func jersey_pattern_colours() -> Array:
		return [Color.WHITE, Color.WHITE, Color.BLACK]


func _ready() -> void:
	get_window().unfocusable = true
	call_deferred("_run")


func _run() -> void:
	var out_dir := ProjectSettings.globalize_path("res://assets/ui/shop/bikes")
	DirAccess.make_dir_recursive_absolute(out_dir)

	var json_txt := FileAccess.get_file_as_string("res://progression/bikes.json")
	var items: Array = JSON.parse_string(json_txt)
	if not (items is Array):
		push_error("Failed to parse res://progression/bikes.json")
		get_tree().quit(1)
		return

	var vp := SubViewport.new()
	vp.size = Vector2i(760, 460)
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.92, 0.94, 0.98)
	env.ambient_light_energy = 0.80
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)

	var key := DirectionalLight3D.new()
	key.light_color = Color(1.0, 0.98, 0.95)
	key.light_energy = 1.90
	key.rotation_degrees = Vector3(-32, 68, 0)
	vp.add_child(key)

	var fill := DirectionalLight3D.new()
	fill.light_color = Color(0.84, 0.90, 1.0)
	fill.light_energy = 0.65
	fill.rotation_degrees = Vector3(-18, 120, 0)
	vp.add_child(fill)

	var rim := DirectionalLight3D.new()
	rim.light_color = Color(1.0, 0.94, 0.84)
	rim.light_energy = 0.72
	rim.rotation_degrees = Vector3(-42, -75, 0)
	vp.add_child(rim)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 1.12
	cam.near = 0.2
	cam.far = 20.0
	cam.look_at_from_position(Vector3(4.0, 0.50, -0.083), Vector3(0.0, 0.50, -0.083), Vector3.UP)
	cam.current = true
	vp.add_child(cam)

	var stage := Node3D.new()
	vp.add_child(stage)
	var host := _Host.new()

	var saved := 0
	for item in items:
		var bid := str(item.get("id", ""))
		var app_id := str(item.get("appearance_id", "rb_road"))
		var extra: Dictionary = item.get("extra_settings", {})
		var fcol := str(extra.get("frame_color", item.get("preview_color", "auto")))
		var tier := str(item.get("tier", "entry"))
		var btype := str(item.get("type", "road"))
		var depth := 28
		if tier == "pro":
			depth = 65 if btype == "aero" else 45
		elif tier == "mid":
			depth = 50 if btype == "aero" else 38
		elif tier == "entry":
			depth = 32
		var wall := "tan" if bid in ["velo_classic", "bike_2_1", "spec_aethos_2"] else "black"

		Settings.rider_model = "pixel_m"
		Settings.bike_model = app_id
		Settings.frame_color = fcol
		Settings.wheel_depth = str(depth)
		Settings.tyre_wall = wall

		for ch in stage.get_children():
			ch.queue_free()
		await get_tree().process_frame

		var pair := GaragePair.new()
		stage.add_child(pair)
		if not pair.build(host, true):
			push_warning("Could not build bike " + bid + " (" + app_id + ")")
			continue
		for mi in pair.find_children("*", "MeshInstance3D", true, false):
			var m_inst := mi as MeshInstance3D
			if m_inst != null:
				m_inst.visible = (m_inst.name == "Bike")
		if pair.rig != null:
			pair.rig.reset_bone_poses()

		await get_tree().process_frame
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

		var img := vp.get_texture().get_image()
		var out_path := out_dir.path_join(bid + ".png")
		img.save_png(out_path)
		saved += 1
		print("Rendered shop bike [%d/%d]: %s (%s, col=%s, depth=%d)" % [saved, items.size(), bid, app_id, fcol, depth])

	print("Done! Rendered %d shop bike previews -> %s" % [saved, out_dir])
	get_tree().quit(0)
