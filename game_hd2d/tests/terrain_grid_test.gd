extends SceneTree
## Run with --headless --path game_hd2d --script res://tests/terrain_grid_test.gd

func _initialize() -> void:
	call_deferred("_run")

# Encode each directed triangle including the skirt flag used by the vertex shader.
# A 512 m tile uses integer coordinates at all supported resolutions.
func _collect(mesh: ArrayMesh, triangles: PackedInt64Array) -> void:
	var arrays := mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var keys := PackedInt64Array()
	for i in points.size():
		keys.append((int(points[i].x) << 11) | (int(points[i].z) << 1) | int(uv2[i].x))
	for i in range(0, indices.size(), 3):
		triangles.append((keys[indices[i]] << 42) | (keys[indices[i + 1]] << 21) | keys[indices[i + 2]])

func _run() -> void:
	var terrain = load("res://scripts/terrain.gd").new()
	terrain.world = load("res://scripts/world_data.gd").new()
	var mi := MeshInstance3D.new()
	terrain.add_child(mi)
	mi.custom_aabb = AABB(Vector3(0, -20, 0), Vector3(512, 150, 512))
	var failed := false
	for sub in [64, 128, 256, 128, 32]:
		terrain._set_grid(mi, sub)
		var expected := PackedInt64Array()
		var actual := PackedInt64Array()
		_collect(terrain._grid_mesh(sub), expected)
		if mi.mesh:
			_collect(mi.mesh, actual)
		for patch in mi.get_children():
			_collect(patch.mesh, actual)
		expected.sort()
		actual.sort()
		if expected.is_empty() or expected != actual:
			push_error("Terrain geometry changed at %d subdivisions" % sub)
			failed = true
		else:
			print("Terrain %d matches all %d triangles" % [sub, actual.size()])
	terrain.free()
	quit(1 if failed else 0)
