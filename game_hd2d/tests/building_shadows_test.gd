extends SceneTree
## Run with --headless --path game_hd2d --script res://tests/building_shadows_test.gd
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var houses = load("res://scripts/voxel_houses.gd")
	var source := ImporterMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	# Two triangles with duplicated vertices along a UV seam.
	var vertices := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP,
		Vector3.UP, Vector3.RIGHT, Vector3(1, 1, 0)])
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 3, 4, 5])
	var coarse := PackedInt32Array([0, 4, 3])
	source.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {2.0: coarse})
	var proxy: ArrayMesh = houses._shadow_mesh(source)
	var surface := proxy.surface_get_arrays(0)
	var merged: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = surface[Mesh.ARRAY_INDEX]
	var ok := merged.size() == 4 and indices.size() == vertices.size()
	for i in indices.size():
		ok = ok and merged[indices[i]] == vertices[i]
	var lod := RenderingServer.mesh_get_surface(proxy.get_rid(), 0).get("lods", []) as Array
	ok = ok and lod.size() == 1 and lod[0].edge_length == 2.0
	for i in coarse.size():
		ok = ok and merged[lod[0].index_data.decode_u16(2 * i)] == vertices[coarse[i]]
	print("Building shadow geometry and LOD match: ", ok)
	quit(0 if ok else 1)
