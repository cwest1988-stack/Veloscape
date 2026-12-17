extends SceneTree
## Turn a heavy scanned / AI-made building (FBX or GLB, millions of triangles) into a compact GLB
## the game can load: real size in metres, standing on y = 0, centred in x, its FRONT EDGE on z = 0
## (the building reaches back into -z, its front faces +z), simplified to about --tris triangles
## with unused vertices dropped. No texture is written: the importer puts a resized PNG beside it.
##   godot --headless --path tools/house_convert --script res://convert.gd -- --in=<file>
##         --out=<file.glb> --scale=<metres per model unit> --tris=<target>
## Prints "HOUSE_OUT {json}" with the result's size.

const PRE_TRIS := 500000   # the simplifier is not used below this many triangles

func _initialize() -> void:
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var err := _convert(str(a.get("in", "")), str(a.get("out", "")), float(a.get("scale", "1")), int(a.get("tris", "40000")),
		int(a.get("far-tris", "3000")))
	if err != "":
		print("HOUSE_ERROR ", err)
	quit()

func _convert(src: String, dst: String, scale: float, target: int, far_target: int) -> String:
	var t0 := Time.get_ticks_msec()
	var fbx := src.get_extension().to_lower() == "fbx"
	var doc: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
	var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
	state.base_path = src.get_base_dir()
	if doc.append_from_file(src, state) != OK:
		return "could not read " + src
	var scene := doc.generate_scene(state)
	if scene == null:
		return "no scene in " + src
	# Every mesh surface, in the scene's own space, as one list of triangles.
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var stack: Array = [[scene, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var top: Array = stack.pop_back()
		var node: Node = top[0]
		var xf: Transform3D = top[1]
		if node is Node3D:
			xf = xf * (node as Node3D).transform
		var mesh: Mesh = null
		if node is MeshInstance3D:
			mesh = (node as MeshInstance3D).mesh
		elif node is ImporterMeshInstance3D and (node as ImporterMeshInstance3D).mesh != null:
			mesh = (node as ImporterMeshInstance3D).mesh.get_mesh()
		if mesh != null:
			for s in mesh.get_surface_count():
				var arr := mesh.surface_get_arrays(s)
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var base := verts.size()
				verts.append_array(xf * v)
				var n = arr[Mesh.ARRAY_NORMAL]
				var nb := Transform3D(xf.basis.orthonormalized(), Vector3.ZERO)
				if n != null and (n as PackedVector3Array).size() == v.size():
					norms.append_array(nb * (n as PackedVector3Array))
				else:
					var blank := PackedVector3Array()
					blank.resize(v.size())
					blank.fill(Vector3.UP)
					norms.append_array(blank)
				var uv = arr[Mesh.ARRAY_TEX_UV]
				if uv != null and (uv as PackedVector2Array).size() == v.size():
					uvs.append_array(uv)
				else:
					var blank2 := PackedVector2Array()
					blank2.resize(v.size())
					uvs.append_array(blank2)
				var ix = arr[Mesh.ARRAY_INDEX]
				if ix != null and not (ix as PackedInt32Array).is_empty():
					for k in (ix as PackedInt32Array):
						idx.append(base + k)
				else:
					for k in v.size():
						idx.append(base + k)
		for c in node.get_children():
			stack.append([c, xf])
	scene.free()
	if idx.size() < 3:
		return "no triangles in " + src
	var src_tris := idx.size() / 3
	# Real size, on the ground, centred in x, front edge (largest z) on z = 0.
	var lo := verts[0]
	var hi := verts[0]
	for p in verts:
		lo = lo.min(p)
		hi = hi.max(p)
	var canon := Transform3D(Basis.from_scale(Vector3.ONE * scale), Vector3(-(lo.x + hi.x) * 0.5, -lo.y, -hi.z) * scale)
	verts = canon * verts
	print("  read %d triangles, %d vertices in %.1f s" % [src_tris, verts.size(), (Time.get_ticks_msec() - t0) / 1000.0])
	# Simplify with Godot's own mesh simplifier and take the level nearest the target.
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
	im.generate_lods(25.0, 60.0, [])
	# The simplifier only takes the first, gentle steps (down to PRE_TRIS): pushed all the way to a
	# few tens of thousands of triangles it smears the texture mapping and melts chimneys and
	# railings. The rest is done by merging vertices on a grid (_cluster), which keeps walls flat
	# and their texture coordinates intact.
	var out_idx := idx
	var levels: Array = []
	for l in im.get_surface_lod_count(0):
		var li := im.get_surface_lod_indices(0, l)
		levels.append(li.size() / 3)
		if li.size() / 3 >= PRE_TRIS:
			out_idx = li
	print("  simplifier levels (triangles): ", levels, " -> starting from ", out_idx.size() / 3, " after %.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	var full := im.get_surface_arrays(0)
	var fv: PackedVector3Array = full[Mesh.ARRAY_VERTEX]
	var fn: PackedVector3Array = full[Mesh.ARRAY_NORMAL]
	var fu: PackedVector2Array = full[Mesh.ARRAY_TEX_UV]
	# Keep only the vertices the chosen triangles use.
	var remap := {}
	var nv := PackedVector3Array()
	var nn := PackedVector3Array()
	var nu := PackedVector2Array()
	var ni := PackedInt32Array()
	ni.resize(out_idx.size())
	for k in out_idx.size():
		var old := out_idx[k]
		var q: int = remap.get(old, -1)
		if q < 0:
			q = nv.size()
			remap[old] = q
			nv.append(fv[old])
			nn.append(fn[old])
			nu.append(fu[old])
		ni[k] = q
	# Models made of millions of loose pieces (thatch, plants) defeat the simplifier: it stops far
	# above the target. Those are finished by merging vertices on a grid (_cluster).
	var method := "as it was"
	if ni.size() / 3 > target * 1.2:
		var cl := _cluster_to(nv, nn, nu, ni, target)
		nv = cl["v"]
		nn = cl["n"]
		nu = cl["uv"]
		ni = cl["i"]
		method = "grid %.0f mm" % (float(cl["cell"]) * 1000.0)
		print("  grid merge: cell %.3f m -> %d triangles after %.1f s" % [float(cl["cell"]), ni.size() / 3, (Time.get_ticks_msec() - t0) / 1000.0])
	var werr := _write_glb(dst, nv, nn, nu, ni)
	if werr != "":
		return werr
	# The distant version, for the game's far level of detail (models.gd reads lod/far.glb).
	var far := _cluster_to(nv, nn, nu, ni, far_target)
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir().path_join("lod"))
	werr = _write_glb(dst.get_base_dir().path_join("lod").path_join("far.glb"), far["v"], far["n"], far["uv"], far["i"])
	if werr != "":
		return werr
	var mesh_out := ArrayMesh.new()
	var oa := []
	oa.resize(Mesh.ARRAY_MAX)
	oa[Mesh.ARRAY_VERTEX] = nv
	mesh_out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, oa)
	var a2 := mesh_out.get_aabb()
	print("HOUSE_OUT ", JSON.stringify({"file": dst.get_file(), "tris": ni.size() / 3, "verts": nv.size(), "source_tris": src_tris,
		"far_tris": (far["i"] as PackedInt32Array).size() / 3, "method": method,
		"width": snappedf(a2.size.x, 0.01), "height": snappedf(a2.size.y, 0.01), "depth": snappedf(a2.size.z, 0.01),
		"seconds": snappedf((Time.get_ticks_msec() - t0) / 1000.0, 0.1)}))
	return ""

func _write_glb(dst: String, v: PackedVector3Array, n: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array) -> String:
	var oa := []
	oa.resize(Mesh.ARRAY_MAX)
	oa[Mesh.ARRAY_VERTEX] = v
	oa[Mesh.ARRAY_NORMAL] = n
	oa[Mesh.ARRAY_TEX_UV] = uv
	oa[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, oa)
	var mat := StandardMaterial3D.new()
	mat.resource_name = "house"
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = dst.get_file().get_basename()
	mi.mesh = mesh
	var root := Node3D.new()
	root.name = "root"
	root.add_child(mi)
	mi.owner = root
	var gd := GLTFDocument.new()
	var gs := GLTFState.new()
	var bad := ""
	if gd.append_from_scene(root, gs) != OK:
		bad = "could not build the GLB"
	elif gd.write_to_filesystem(gs, dst) != OK:
		bad = "could not write " + dst
	root.free()
	return bad

## Merge vertices on a grid, finding the cell size that gives about `target` triangles.
func _cluster_to(v: PackedVector3Array, n: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array, target: int) -> Dictionary:
	var cell := 0.08
	var best := {}
	for attempt in 4:
		var r := _cluster(v, n, uv, idx, cell)
		r["cell"] = cell
		var t: int = (r["i"] as PackedInt32Array).size() / 3
		if best.is_empty() or absi(t - target) < absi((best["i"] as PackedInt32Array).size() / 3 - target):
			best = r
		if t == 0 or absf(float(t) / target - 1.0) < 0.12:
			break
		cell = clampf(cell * sqrt(float(t) / target), 0.01, 2.0)   # triangles go roughly with 1 / cell^2
	return best

## Every vertex moves to the average of its grid cell. Vertices of one cell stay separate where
## their texture coordinates are far apart (different islands of the atlas, 64 x 64 blocks): each
## keeps coherent texture coordinates, and as they share the cell's position no cracks open.
## Triangles that collapse, or repeat one already kept, are dropped.
func _cluster(v: PackedVector3Array, n: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array, cell: float) -> Dictionary:
	var cell_id := {}                      # Vector3i -> cell number
	var cell_sum := PackedVector3Array()
	var cell_cnt := PackedInt32Array()
	var vert_id := {}                      # Vector3i(cell number, u block, v block) -> new vertex
	var new_cell := PackedInt32Array()     # new vertex -> its cell
	var new_n := PackedVector3Array()
	var new_uv := PackedVector2Array()
	var map := PackedInt32Array()          # source vertex -> new vertex
	map.resize(v.size())
	var inv := 1.0 / cell
	for k in v.size():
		var p := v[k]
		var ck := Vector3i(floori(p.x * inv), floori(p.y * inv), floori(p.z * inv))
		var c: int = cell_id.get(ck, -1)
		if c < 0:
			c = cell_sum.size()
			cell_id[ck] = c
			cell_sum.append(Vector3.ZERO)
			cell_cnt.append(0)
		cell_sum[c] += p
		cell_cnt[c] += 1
		var t := uv[k]
		var vk := Vector3i(c, floori(t.x * 64.0), floori(t.y * 64.0))
		var q: int = vert_id.get(vk, -1)
		if q < 0:
			q = new_cell.size()
			vert_id[vk] = q
			new_cell.append(c)
			new_n.append(Vector3.ZERO)
			new_uv.append(t)
		new_n[q] += n[k]
		map[k] = q
	var out_i := PackedInt32Array()
	var seen := {}
	for t3 in range(0, idx.size() - 2, 3):
		var a := map[idx[t3]]
		var b := map[idx[t3 + 1]]
		var c2 := map[idx[t3 + 2]]
		var ca := new_cell[a]
		var cb := new_cell[b]
		var cc := new_cell[c2]
		if ca == cb or cb == cc or ca == cc:
			continue
		var lo := mini(ca, mini(cb, cc))
		var hi := maxi(ca, maxi(cb, cc))
		var key := Vector3i(lo, ca + cb + cc - lo - hi, hi)
		if seen.has(key):
			continue
		seen[key] = true
		out_i.append(a)
		out_i.append(b)
		out_i.append(c2)
	# Drop vertices no triangle uses.
	var used := PackedInt32Array()
	used.resize(new_cell.size())
	used.fill(-1)
	var ov := PackedVector3Array()
	var on := PackedVector3Array()
	var ouv := PackedVector2Array()
	for k in out_i.size():
		var q2 := out_i[k]
		if used[q2] < 0:
			used[q2] = ov.size()
			var c3 := new_cell[q2]
			ov.append(cell_sum[c3] / float(cell_cnt[c3]))
			on.append(new_n[q2].normalized() if new_n[q2].length_squared() > 1e-12 else Vector3.UP)
			ouv.append(new_uv[q2])
		out_i[k] = used[q2]
	return {"v": ov, "n": on, "uv": ouv, "i": out_i}
