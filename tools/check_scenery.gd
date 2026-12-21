extends SceneTree
## godot --headless --path game_hd2d --script ../tools/check_scenery.gd
## Inspect before sprite replacements. Check cold import and cached meshes with the same test.
func _initialize():
	call_deferred("check")

func check():
	var models = load("res://scripts/models.gd").new()
	var assets: String = root.get_node("Settings").assets_dir()
	models.load_all(assets.path_join("models"))
	var pending: Dictionary = models._scenery.duplicate()
	var checked := 0
	var errors := 0
	for slot in models.variants:
		for v in models.variants[slot]:
			var key: String = slot + "/" + v.name.get_basename()
			if not pending.has(key):
				continue
			var maps: Array = pending[key]
			pending.erase(key)
			for lod in ["near", "far"]:
				var mesh: ArrayMesh = v[lod]
				var found := false
				for i in mesh.get_surface_count():
					if i >= maps.size() or maps[i] == "":
						continue
					var mat := mesh.surface_get_material(i) as ShaderMaterial
					if not mat or mat.get_shader_parameter("painted_grid") != true:
						push_error("%s %s surface %d lacks pixel art" % [key, lod, i])
						errors += 1
						continue
					var tex: Texture2D = mat.get_shader_parameter("albedo_tex")
					var src := Image.load_from_file(models._scenery_dir.path_join(maps[i]))
					if not tex or not src or tex.get_size() != Vector2(src.get_size()):
						push_error("%s %s surface %d has wrong atlas" % [key, lod, i])
						errors += 1
					found = true
				if found:
					checked += 1
				else:
					push_error("No painted surfaces on %s %s" % [key, lod])
					errors += 1
	print("Scenery LODs checked: ", checked, ", unmatched models: ", pending.keys(), ", errors: ", errors)
	quit(0 if checked > 0 and pending.is_empty() and errors == 0 else 1)
