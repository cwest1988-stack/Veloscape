class_name Terrain
extends Node3D
## Streams 512 m terrain chunks around the camera with distance-based mesh LOD.
## Chunks near the route use the detailed 2 m tiles; everything else uses the 16 m base map.

const TERRAIN_SHADER := preload("res://shaders/terrain.gdshader")

var world: WorldData
var preset: Dictionary
var base_material: ShaderMaterial
var chunks := {}             # Vector2i -> Dictionary
var meshes := {}             # subdivisions and patch coordinates -> ArrayMesh
var scatter_far := 1500.0
# Only a corridor along the route is drawn: chunks within ROUTE_REACH of it (the fog, which thickens
# towards the view distance, hides the edge).
const ROUTE_REACH := 1500.0
var _near_route := {}        # Vector2i -> true
var near_r := 0.0            # update() also counts the chunks still to build within this distance...
var pending_near := 0        # ...here (main's intro waits only for those: the corridor near the rider)

func setup(w: WorldData, p: Dictionary, shared: Dictionary) -> void:
	world = w
	preset = p
	scatter_far = p["scatter"]
	_near_route = _route_chunks(minf(ROUTE_REACH, float(p["view"])))
	base_material = ShaderMaterial.new()
	base_material.shader = TERRAIN_SHADER
	for k in shared:
		base_material.set_shader_parameter(k, shared[k])
	base_material.set_shader_parameter("snowline", w.snowline)
	base_material.set_shader_parameter("sea_level", w.sea_level)

## Chunks any part of which lies within `reach` metres of the route.
func _route_chunks(reach: float) -> Dictionary:
	var out := {}
	var ts := world.tile_size
	var step := 25.0
	var s := 0.0
	while s <= world.length:
		var p: Vector3 = world.pose_at(s)["pos"]
		for j in range(int(floor((p.z - reach) / ts)), int(floor((p.z + reach) / ts)) + 1):
			for i in range(int(floor((p.x - reach) / ts)), int(floor((p.x + reach) / ts)) + 1):
				var ij := Vector2i(i, j)
				if out.has(ij):
					continue
				var dx := maxf(maxf(i * ts - p.x, 0.0), p.x - (i + 1) * ts)
				var dz := maxf(maxf(j * ts - p.z, 0.0), p.z - (j + 1) * ts)
				if dx * dx + dz * dz <= reach * reach:
					out[ij] = true
		s += step
	return out

# Cache the minimum road ceiling once per mesh vertex. The camera and
# sun cascades use the original shader until the worker finishes.
var _ceiling_jobs: Array = []
# Experimental: the warm moving benchmark on Arc showed no consistent FPS gain.
var _cache_ceilings := not OS.has_feature("web") and OS.get_cmdline_user_args().has("--ceiling-cache")

static func _filter_ceiling(data: PackedFloat32Array, n: int, sub: int, out: Dictionary) -> void:
	var k := (n - 1) / sub
	var side := sub + 1
	var rows := PackedFloat32Array()
	rows.resize(n * side)
	for y in n:
		var row := y * n
		for x in side:
			var v := 1.0e9
			for i in range(row + maxi(0, x * k - k), row + mini(n, x * k + k + 1)):
				v = minf(v, data[i])
			rows[y * side + x] = v
	var result := PackedFloat32Array()
	result.resize(side * side)
	for y in side:
		var start := maxi(0, y * k - k) * side
		var end := mini(n, y * k + k + 1) * side
		for x in side:
			var v := 1.0e9
			for i in range(start + x, end + x, side):
				v = minf(v, rows[i])
			result[y * side + x] = v
	out["pixels"] = result

func _collect_ceilings(drain := false) -> void:
	for i in range(_ceiling_jobs.size() - 1, -1, -1):
		var job: Dictionary = _ceiling_jobs[i]
		if not drain and not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		_ceiling_jobs.remove_at(i)
		var c = chunks.get(job.ij)
		if drain or c == null or c.mat != job.mat or c.sub != job.sub:
			continue
		var side: int = job.sub + 1
		var img := Image.create_from_data(side, side, false, Image.FORMAT_RF, job.out.pixels.to_byte_array())
		job.mat.set_shader_parameter("ceiling_tex", ImageTexture.create_from_image(img))
		job.mat.set_shader_parameter("ceil_k", 0)
		# Limit uploads when several background tasks complete together.
		break

func _exit_tree() -> void:
	_collect_ceilings(true)

func clear() -> void:
	_collect_ceilings(true)
	for ij in chunks:
		chunks[ij]["mi"].queue_free()
		if world != null:
			world.mark_drawn(ij, false)
	chunks.clear()

## Desired subdivision count for a chunk at distance d (m).
func _desired(ij: Vector2i, d: float, lod: float) -> Dictionary:
	var hi := world.tile_exists(ij) and d < 2200.0 * lod
	var sub := 16
	if hi:
		if d < 260.0 * lod: sub = 256
		elif d < 700.0 * lod: sub = 128
		elif d < 1500.0 * lod: sub = 64
		else: sub = 32
	else:
		sub = 32 if d < 2500.0 * lod else 16
	if Settings.lite:
		sub = mini(sub, 64)          # the lite build: one vertex every 8 m at most (the road ceiling still holds)
	return {"hi": hi, "sub": sub}

func update(cam: Vector3, budget_ms: float) -> int:
	var t0 := Time.get_ticks_usec()
	if not _ceiling_jobs.is_empty():
		_collect_ceilings()
	var ts := world.tile_size
	var view: float = preset["view"]
	# Resolve command-line overrides once per update, outside the tile loop.
	var lod := Settings.lod_for("terrain", preset)
	var ci := int(floor(cam.x / ts))
	var cj := int(floor(cam.z / ts))
	var r := int(ceil(view / ts)) + 1
	var todo: Array = []
	var wanted := {}
	for j in range(maxi(world.j0, cj - r), mini(world.j1, cj + r) + 1):
		for i in range(maxi(world.i0, ci - r), mini(world.i1, ci + r) + 1):
			var ij := Vector2i(i, j)
			if not _near_route.is_empty() and not _near_route.has(ij):
				continue
			if not world.draws_tile(ij):     # a journey section: another loaded section draws this tile
				continue
			var d := _rect_dist(cam, ij)
			if d > view:
				continue
			wanted[ij] = true
			var want := _desired(ij, d, lod)
			var c = chunks.get(ij)
			if c == null or c["sub"] != want["sub"] or c["hi"] != want["hi"]:
				todo.append([d, ij, want])
	# Remove chunks far outside the view.
	for ij in chunks.keys():
		if not wanted.has(ij) and (_rect_dist(cam, ij) > view + ts or not world.draws_tile(ij)):
			chunks[ij]["mi"].queue_free()
			chunks.erase(ij)
			world.mark_drawn(ij, false)
	todo.sort_custom(func(a, b): return a[0] < b[0])
	var built := 0
	pending_near = 0
	for item in todo:
		if float(item[0]) < near_r:
			pending_near += 1
	for item in todo:
		_build_chunk(item[1], item[2], item[0])
		built += 1
		if float(item[0]) < near_r:
			pending_near -= 1
		if (Time.get_ticks_usec() - t0) / 1000.0 > budget_ms:
			break
	return todo.size() - built

func _rect_dist(cam: Vector3, ij: Vector2i) -> float:
	var ts := world.tile_size
	var dx := maxf(maxf(ij.x * ts - cam.x, 0.0), cam.x - (ij.x + 1) * ts)
	var dz := maxf(maxf(ij.y * ts - cam.z, 0.0), cam.z - (ij.y + 1) * ts)
	return sqrt(dx * dx + dz * dz)

func _build_chunk(ij: Vector2i, want: Dictionary, d: float) -> void:
	var c = chunks.get(ij)
	if c == null:
		var mi := MeshInstance3D.new()
		mi.position = Vector3(ij.x * world.tile_size, 0, ij.y * world.tile_size)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mi)
		c = {"mi": mi, "sub": -1, "hi": null, "mat": null}
		chunks[ij] = c
		world.mark_drawn(ij, true)
	var mi: MeshInstance3D = c["mi"]
	if c["hi"] != want["hi"]:
		var mat: ShaderMaterial = base_material.duplicate()
		var hi: bool = want["hi"]
		var n := world.hi_n if hi else int(round(world.tile_size / world.base_res)) + 1
		var himg: Image
		var wa: Image
		var wb: Image
		if hi:
			var h := world.load_tile_heights(ij)
			if h.size() != world.hi_n * world.hi_n:
				hi = false
				n = int(round(world.tile_size / world.base_res)) + 1
			else:
				himg = Image.create_from_data(n, n, false, Image.FORMAT_RF, h.to_byte_array())
				wa = WorldData.read_png(world.tile_path(ij, "_a.png"))
				wb = WorldData.read_png(world.tile_path(ij, "_b.png"))
				if world.banks != null and wa != null and wb != null:
					world.banks.patch_weights(ij, wa, wb)     # (V-014) mud bed, no rock or forest under the banks
		if not hi:
			himg = world.base_region(world.base_h_img, ij)
			wa = world.base_region(world.base_wa_img, ij)
			wb = world.base_region(world.base_wb_img, ij)
		if wa == null or wb == null:
			wa = Image.create(n, n, false, Image.FORMAT_RGBA8)
			wb = Image.create(n, n, false, Image.FORMAT_RGBA8)
		# Road ceiling (builder ceiling.py): the shader clamps terrain under it at every LOD.
		var cimg: Image = null
		if hi:
			var cpath := world.tile_path(ij, "_c.zf32")
			var cd := WorldData.read_zf32(cpath) if FileAccess.file_exists(cpath) else PackedFloat32Array()
			# (V-014) the banks' water and deck ceiling merged in: the same window keeps terrain under the water and
			# the strips at every LOD (a tile with no road ceiling gets one)
			if world.banks != null and world.banks.has_tile(ij):
				cd = world.banks.merge_ceiling(ij, cd)
			if cd.size() == n * n:
				cimg = Image.create_from_data(n, n, false, Image.FORMAT_RF, cd.to_byte_array())
			# (V-014 natural channels) the carved streams' far-LOD ceiling (the shader's chan_k)
			var chd := world.banks.chan_ceiling(ij) if world.banks != null and world.banks.has_tile(ij) else PackedFloat32Array()
			mat.set_shader_parameter("has_chan", chd.size() == n * n)
			if chd.size() == n * n:
				mat.set_shader_parameter("chan_tex", ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RF, chd.to_byte_array())))
		elif world.base_c_img != null:
			cimg = world.base_region(world.base_c_img, ij)
		# Testing: --no-road-ceiling turns the LOD clamp off (to compare before/after).
		if "--no-road-ceiling" in OS.get_cmdline_user_args():
			cimg = null
		mat.set_shader_parameter("has_ceiling", cimg != null)
		c["ceiling"] = cimg if _cache_ceilings else null
		if cimg != null and not _cache_ceilings:
			mat.set_shader_parameter("ceiling_tex", ImageTexture.create_from_image(cimg))
		c["n"] = n
		wa.generate_mipmaps()
		wb.generate_mipmaps()
		mat.set_shader_parameter("height_tex", ImageTexture.create_from_image(himg))
		mat.set_shader_parameter("weights_a", ImageTexture.create_from_image(wa))
		mat.set_shader_parameter("weights_b", ImageTexture.create_from_image(wb))
		mat.set_shader_parameter("tex_n", float(n))
		mat.set_shader_parameter("chunk_size", world.tile_size)
		mi.material_override = mat
		c["mat"] = mat
		c["hi"] = want["hi"]
		# Height range for culling.
		var mn := INF
		var mx := -INF
		var data := himg.get_data().to_float32_array()
		for v in data:
			mn = minf(mn, v)
			mx = maxf(mx, v)
		mi.custom_aabb = AABB(Vector3(0, mn - 20.0, 0), Vector3(world.tile_size, mx - mn + 40.0, world.tile_size))
	var mat2: ShaderMaterial = c["mat"]
	# No instanced trees beyond the scatter distance or outside the corridor: draw a canopy instead.
	mat2.set_shader_parameter("canopy", 0.0 if (want["hi"] and d < scatter_far) else 1.0)
	c["sub"] = want["sub"]
	# Vertices are k texels apart at this LOD: each takes the lowest road ceiling within +-k texels,
	# so no triangle can rise through a road it spans.
	var tn: int = c.get("n", world.hi_n)
	mat2.set_shader_parameter("ceil_k", maxi(1, int(round(float(tn - 1) / float(want["sub"])))))
	mat2.set_shader_parameter("chan_k", maxi(1, int(round(float(tn - 1) / float(want["sub"])))))
	if c.ceiling != null:
		mat2.set_shader_parameter("ceiling_tex", ImageTexture.create_from_image(c.ceiling))
		# Only aligned grids have an integer texel stride. Keep the general
		# shader for all other grids and single-threaded web exports.
		var sub: int = want["sub"]
		if (tn - 1) % sub == 0 and c.ceiling.get_format() == Image.FORMAT_RF:
			var out := {}
			var data: PackedFloat32Array = c.ceiling.get_data().to_float32_array()
			var task := WorkerThreadPool.add_task(_filter_ceiling.bind(data, tn, sub, out), false, "Road ceiling")
			_ceiling_jobs.append({"task": task, "ij": ij, "sub": sub, "mat": mat2, "out": out})
	_set_grid(mi, want["sub"])

# Keep the tile origin and shader coordinates identical. Split dense grids
# only, so the camera and each shadow cascade can reject whole patches.
func _set_grid(mi: MeshInstance3D, sub: int) -> void:
	var parts := 4 if sub >= 256 else (2 if sub >= 128 else 1)
	var bounds := mi.custom_aabb
	var width := world.tile_size / parts
	# The original instance owns the full height bounds and the shared material.
	mi.mesh = _grid_mesh(sub) if parts == 1 else null
	while mi.get_child_count() > (parts * parts if parts > 1 else 0):
		mi.get_child(-1).free()
	if parts == 1:
		return
	for z in parts:
		for x in parts:
			var index := z * parts + x
			if index == mi.get_child_count():
				mi.add_child(MeshInstance3D.new())
			var patch := mi.get_child(index) as MeshInstance3D
			patch.material_override = mi.material_override
			patch.mesh = _grid_mesh(sub, parts, x, z)
			patch.custom_aabb = AABB(Vector3(x * width, bounds.position.y, z * width),
				Vector3(width, bounds.size.y, width))

func set_canopy_for_distance(cam: Vector3) -> void:
	for ij in chunks:
		var c = chunks[ij]
		var d := _rect_dist(cam, ij)
		c["mat"].set_shader_parameter("canopy", 0.0 if (c["hi"] and d < scatter_far) else 1.0)

## Flat grid over [0, size]^2 with downward skirts (UV2.x = 1) to hide LOD cracks.
func _grid_mesh(resolution: int, parts := 1, column := 0, row := 0) -> ArrayMesh:
	var key := Vector4i(resolution, parts, column, row)
	if meshes.has(key):
		return meshes[key]
	var sub := resolution / parts
	var size := world.tile_size
	var verts := PackedVector3Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	var n := sub + 1
	var step := size / resolution
	for z in n:
		for x in n:
			verts.append(Vector3((column * sub + x) * step, 0, (row * sub + z) * step))
			uv2.append(Vector2.ZERO)
	for z in sub:
		for x in sub:
			var a := z * n + x
			var b := a + 1
			var c := a + n
			var d := c + 1
			idx.append_array([a, b, c, b, d, c])
	# Skirts along the four edges.
	var edges := [
		range(0, n), # top row z=0
		range(sub * n, n * n), # bottom row
		range(0, n * n, n), # left col
		range(sub, n * n, n), # right col
	]
	var flips := [true, false, false, true]
	# Internal patch boundaries share the same vertices and need no skirts.
	var outer := [row == 0, row == parts - 1, column == 0, column == parts - 1]
	for e in 4:
		if not outer[e]:
			continue
		var ring: Array = edges[e]
		var base := verts.size()
		for k in ring:
			verts.append(verts[k])
			uv2.append(Vector2(1, 0))
		for k in ring.size() - 1:
			var a: int = ring[k]
			var b: int = ring[k + 1]
			var a2 := base + k
			var b2 := base + k + 1
			if flips[e]:
				idx.append_array([a, a2, b, b, a2, b2])
			else:
				idx.append_array([a, b, a2, b, b2, a2])
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	meshes[key] = mesh
	return mesh
