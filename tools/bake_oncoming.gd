extends SceneTree
## Run from the repo root with Godot --path game_hd2d --script ../tools/bake_oncoming.gd.
## This standalone process changes only in-memory kit choices. Never save player settings.
const SIZE := 128
const TILE := 112
const STEPS := 8

func _initialize():
	call_deferred("bake")

func bake():
	var views = load("res://scripts/oncoming.gd")
	var settings = root.get_node("Settings")
	var dest: String = settings.assets_dir().path_join("models_hd2d/oncoming")
	DirAccess.make_dir_recursive_absolute(dest)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	cam.fov = 45.0
	var centre := Vector3.UP * 0.92
	var distance := root.size.y * 2.6 / (2.0 * tan(deg_to_rad(cam.fov) * 0.5) * 2.0 * (SIZE - 0.25))
	for kit in [["pixel_f", "canyon_aeroad", "red", "white", "light"],
			["pixel_m", "canyon_aeroad", "yellow", "black", "brown"],
			["pixel_f", "supersix_54", "purple", "black", "tan"],
			["pixel_m", "supersix_54", "green", "white", "olive"]]:
		settings.rider_model = kit[0]
		settings.bike_model = kit[1]
		settings.jersey_color = kit[2]
		settings.helmet_color = kit[3]
		settings.skin_tone = kit[4]
		settings.jersey_pattern = "plain"
		settings.shorts_color = "black"
		settings.frame_color = "auto"
		var rider = load("res://scripts/rider.gd").new()
		root.add_child(rider)
		if rider.garage_pair == null:
			quit(1)
			return
		var sprite = load("res://scripts/sprite_rider.gd").new()
		root.add_child(sprite)
		sprite.setup(rider, cam, null, {"sprite-lines": str(root.size.y)})
		sprite.set_process(false)
		var sheet := Image.create(TILE * STEPS * 2, TILE * views.YAWS.size(), false, Image.FORMAT_RGBA8)
		for view in views.YAWS.size() * 2:
			var row: int = view / 2
			var yaw := deg_to_rad(float(views.YAWS[row]))
			var pitch: float = views.elevation(yaw, view % 2)
			var ray := Vector3.FORWARD.rotated(Vector3.RIGHT, pitch).rotated(Vector3.UP, yaw)
			cam.look_at_from_position(centre + ray * distance, centre, Vector3.UP)
			for step in STEPS:
				rider.garage_pair.roll = step * TAU / STEPS
				rider.garage_pair.step(84.0, 8.0, false, 0.0, 0.0, float(step) / STEPS)
				sprite._force = true
				sprite._process(0.1)
				await RenderingServer.frame_post_draw
				sprite._clean_now(sprite.vp_clean)
				await RenderingServer.frame_post_draw
				var frame: Image = sprite.vp_clean.get_texture().get_image()
				if frame.get_width() != SIZE or frame.get_used_rect().size.y < 60:
					print("Invalid sprite ", frame.get_size(), " ", frame.get_used_rect())
					quit(1)
					return
				frame.convert(Image.FORMAT_RGBA8)
				var crop := Rect2i(8, 8, TILE, TILE)
				if not crop.encloses(frame.get_used_rect()):
					push_error("Clipped rider at view %d" % view)
					quit(1)
					return
				sheet.blit_rect(frame, crop, Vector2i(step + (view % 2) * STEPS, row) * TILE)
		var file := dest.path_join("%s_%s.png" % [kit[0], kit[1]])
		if sheet.save_png(file) != OK:
			quit(1)
			return
		print("BAKED ",file)
		sprite.queue_free()
		rider.queue_free()
		await process_frame
	quit()
