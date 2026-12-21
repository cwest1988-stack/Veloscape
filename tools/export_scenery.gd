extends SceneTree
## Run with Godot --headless --path game_hd2d --script ../tools/export_scenery.gd -- OUTPUT
## Export in the actual merged surface order, including external diffuse maps.
func _initialize():
	call_deferred("export_maps")

func export_maps():
	var dest := OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(dest)
	var models = load("res://scripts/models.gd").new()
	var index := {}
	for slot in ["tree_broad", "tree_conifer", "ground_cover", "climb_arch", "telegraph_pole",
			"house_flats", "house_shop", "house_pub", "house_church", "village_church", "farmstead"]:
		for path in models._find_files(root.get_node("Settings").assets_dir().path_join("models/" + slot)):
			var name: String = path.get_file().get_basename()
			if name.begins_with("px_"):
				continue
			var mesh: ArrayMesh = models._read_mesh(path)
			models._attach_texture(mesh, path)
			var key: String = slot + "/" + name
			var maps := []
			for i in mesh.get_surface_count():
				var mat := mesh.surface_get_material(i) as BaseMaterial3D
				if not mat or not mat.albedo_texture:
					maps.append("")
					continue
				var img := mat.albedo_texture.get_image()
				if img.is_compressed():
					img.decompress()
				var file := "%s_%s_%d.png" % [slot, name, i]
				if img.save_png(dest.path_join(file)) != OK:
					quit(1)
					return
				maps.append(file)
			index[key] = maps
	FileAccess.open(dest.path_join("sources.json"), FileAccess.WRITE).store_string(JSON.stringify(index, "  "))
	quit()
