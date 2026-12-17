extends RefCounted
## Continuous hedges (owner, 15 Nov 2026: "start again with hedges and hedgerows, it should be a solid
## seamless bush, instead it just looks individual blocks with gaps between them").
##
## The builder still writes hedges as 2-3.5 m pieces ("hedge", "hedge_low" instances: X = the piece
## from end to end, Y = height, Z = depth). Instead of a model per piece, this joins pieces whose ends
## meet into runs and sweeps ONE mesh along each run:
##   - a core: a rounded arch cross-section (squarer when trimmed) following the run's smoothed line,
##     its height and depth easing from piece to piece, standing on the ground (sampled per ring),
##     with rounded ends where a run stops (gateways, junctions);
##   - leaf cards scattered over the core's surface (near mesh only), cut out with ragged edges.
## hedge_row.gdshader bulges both by world-space noise, so the lumps carry on across pieces, cells and
## tiles. Built per tile on a worker thread (Scatter starts it, then hands each cell its near / far
## meshes); nothing in the world package changes.

const SHADER := preload("res://shaders/hedge_row.gdshader")
const TEX := "hedge_leaves.png"
const SPRAY_TEX := "hedge_sprays.png"
const SPRAY_DENSITY := 0.75   # sprigs per m2 of surface sticking out of an untrimmed hedge (fewer trimmed)
const SHOOTS_PER_M := 3.0     # tall shoots per metre along the top of an untrimmed hedge
const JOIN := 0.08            # m: piece ends closer than this belong to one run
const NEAR_STEP := 0.6        # m between core rings, near mesh
const FAR_STEP := 2.5
const NEAR_PROFILE := 10      # segments over the arch
const FAR_PROFILE := 5
const CLUMP_DENSITY := 1.0    # leaf clumps (crossed card pairs, 0.7-1.25 m) per m2 of hedge surface
## Leaf shells (owner, 16 Nov 2026: "these hedges just dont look real"): the near mesh's surface is
## several copies of the swept body at these depths under the surface (m, inner to outer), each showing
## a scatter of real-size photographed leaves (hedge_row.gdshader), so you look INTO layers of small
## leaves with dark between them, as into a real hedge, instead of at big painted clumps.
const SHELLS := [0.26, 0.17, 0.08, 0.0]
## Twig cards (owner, 16 Nov 2026: "would you say the hedges looked real now? i wouldnt"): with the
## true-colour sprig atlases present (tools/make_hedge_twigs.py) the near mesh is built like the trees:
## a dark core, and photographed sprigs growing out of it (one quad = one of 16 sprigs of an atlas,
## base inside the hedge, pointing out and up, turned any way round), this many per m2 of surface.
## The leaf shells, clumps and drawn sprigs below are then not made.
const TWIG_TEX := ["hedge_twigs_hawthorn", "hedge_twigs_hazel"]
const TWIG_DENSITY := 16.0
const CORE_INSET := 0.35      # m: the near mesh's core sits this far inside the clumps (dark interior)
const CLUSTER_TEX := "hedge_clusters.png"
const CARD_UV := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]   # top left, top right, bottom right, bottom left
const FOOT := 0.45            # m: the core's feet go this far under the ground
const TANGENT_REACH := 1.0    # m either side: the line's direction (rounds sharp corners a little)

static var _mats := {}

## ---- HD-2D pixel hedgerows (owner, 29 Nov 2026: "i want the exact same pixel style heges and walls. make them",
## with an overgrown hawthorn / hazel lane as the reference). With the art of tools/make_hedge_pixel_art.py
## (assets/textures_hd2d/country/hedge_*) every hedge is built as a pixel-art hedgerow: lane / field hedges brought
## down to HD_LO-HD_HI m (the fields show over them), an uneven top, the swept body wearing the pixel leaf tile, leafy
## clumps and tall shoots baked in as camera-facing cards along the top and upper faces (the ragged outline), and long
## grass, nettles, cow parsley, brambles and flowers along the feet (never on a road, side road, junction or
## pavement). shaders/hd_hedge.gdshader draws them. main.gd: --no-hd-hedges (the plain painted body of before),
## --hedge-h=<x> (lane / field hedge height x this; 1 = the builder's heights, i.e. today's).
const HD_DIR := "textures_hd2d/country"
const HD_SHADER := preload("res://shaders/hd_hedge.gdshader")
static var hd := true
static var hd_h := 0.68
static var _hd_art := {}           # card kind -> [PackedFloat32Array(x, y, w, h, hazel)]
static var _hd_tex := {}
static var _hd_mats := {}
const HD_LO := 1.25                # m: with hd_h < 1, lane / field hedges at least ...
const HD_HI := 1.9                 # ... and at most this tall
const HD_STEP := 0.5               # m between rings of the near body
const HD_TOP_PER_M := 7.0          # cards per metre along the top of an untrimmed hedge (fewer trimmed)
const HD_FACE_PER_M := 4.5         # cards per metre on each face

static func hd_available() -> bool:
	var d := Settings.assets_dir().path_join(HD_DIR)
	for f in ["hedge_tile.png", "hedge_tile_low.png", "hedge_cards.png", "hedge_pal.png", "hedge_art.json"]:
		if not FileAccess.file_exists(d.path_join(f)):
			return false
	return true

static func hd_art() -> Dictionary:
	if _hd_art.is_empty():
		var j = JSON.parse_string(FileAccess.get_file_as_string(Settings.assets_dir().path_join(HD_DIR).path_join("hedge_art.json")))
		if typeof(j) == TYPE_DICTIONARY:
			for c in j.get("cards", []):
				var k: String = c["kind"]
				if not _hd_art.has(k):
					_hd_art[k] = []
				var nm: String = c["name"]
				(_hd_art[k] as Array).append(PackedFloat32Array([float(c["x"]), float(c["y"]), float(c["w"]), float(c["h"]),
					1.0 if nm.contains("_hz") else 0.0]))
	return _hd_art

static func _hd_texture(file: String, mip: bool) -> ImageTexture:
	var key := file + ("_m" if mip else "")
	if not _hd_tex.has(key):
		var img := Image.load_from_file(Settings.assets_dir().path_join(HD_DIR).path_join(file))
		if img != null and mip:
			img.generate_mipmaps()
		_hd_tex[key] = ImageTexture.create_from_image(img) if img != null else null
	return _hd_tex[key]

static func hd_material(evergreen: bool) -> ShaderMaterial:
	if _hd_mats.has(evergreen):
		return _hd_mats[evergreen]
	var m := ShaderMaterial.new()
	m.shader = HD_SHADER
	m.set_shader_parameter("evergreen", evergreen)
	m.set_shader_parameter("body_tex", _hd_texture("hedge_tile.png", false))
	m.set_shader_parameter("body_low_tex", _hd_texture("hedge_tile_low.png", false))
	m.set_shader_parameter("cards_tex", _hd_texture("hedge_cards.png", false))
	m.set_shader_parameter("cards_cov", _hd_texture("hedge_cards.png", true))
	m.set_shader_parameter("pal", _hd_texture("hedge_pal.png", false))
	_hd_mats[evergreen] = m
	return m

static func available() -> bool:
	return FileAccess.file_exists(Settings.assets_dir().path_join("textures").path_join(TEX))

static func twigs_available() -> bool:
	var dir := Settings.assets_dir().path_join("textures")
	for t in TWIG_TEX:
		if not FileAccess.file_exists(dir.path_join(t + ".png")) or not FileAccess.file_exists(dir.path_join(t + "_mask.png")):
			return false
	return true

static func material(evergreen: bool) -> ShaderMaterial:
	if hd and hd_available():
		return hd_material(evergreen)
	if _mats.has(evergreen):
		return _mats[evergreen]
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("evergreen", evergreen)
	m.set_shader_parameter("twig_mode", twigs_available())
	var img := Image.load_from_file(Settings.assets_dir().path_join("textures").path_join(TEX))
	if img != null:
		img.generate_mipmaps()
		m.set_shader_parameter("leaves", ImageTexture.create_from_image(img))
	var cl_path := Settings.assets_dir().path_join("textures").path_join(CLUSTER_TEX)
	if FileAccess.file_exists(cl_path):
		var cimg := Image.load_from_file(cl_path)
		if cimg != null:
			cimg.generate_mipmaps()
			m.set_shader_parameter("clusters", ImageTexture.create_from_image(cimg))
	for k in TWIG_TEX.size():
		var base := Settings.assets_dir().path_join("textures").path_join(TWIG_TEX[k])
		if not twigs_available():
			break
		var timg := Image.load_from_file(base + ".png")
		var mimg := Image.load_from_file(base + "_mask.png")
		if timg == null or mimg == null:
			continue
		timg.generate_mipmaps()
		mimg.generate_mipmaps()
		var sfx := "a" if k == 0 else "b"
		m.set_shader_parameter("twigs_" + sfx, ImageTexture.create_from_image(timg))
		var mtex := ImageTexture.create_from_image(mimg)
		m.set_shader_parameter("twig_mask_" + sfx, mtex)
		m.set_shader_parameter("twig_mask_" + sfx + "_n", mtex)
		m.set_shader_parameter("twig_px", float(timg.get_width()))
	var sp_path := Settings.assets_dir().path_join("textures").path_join(SPRAY_TEX)
	if FileAccess.file_exists(sp_path):
		var simg := Image.load_from_file(sp_path)
		if simg != null:
			simg.generate_mipmaps()
			m.set_shader_parameter("sprays", ImageTexture.create_from_image(simg))
	_mats[evergreen] = m
	return m

## Vertex buffer for one cell and level of detail (methods append to its own arrays: packed arrays
## held in an Array would be copied on every append).
class Buf:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	var cu := PackedFloat32Array()      # HD-2D: CUSTOM0 per vertex (card corner offset x / y, kind, random)

	## (HD-2D) a vertex with its CUSTOM0
	func add_c(p: Vector3, nr: Vector3, t: Vector2, t2: Vector2, c: Color, q: Vector4) -> int:
		cu.append(q.x); cu.append(q.y); cu.append(q.z); cu.append(q.w)
		return add(p, nr, t, t2, c)

	func add(p: Vector3, nr: Vector3, t: Vector2, t2: Vector2, c: Color) -> int:
		v.append(p)
		n.append(nr)
		uv.append(t)
		uv2.append(t2)
		col.append(c)
		return v.size() - 1

	func quad(a: int, b: int, c: int, d: int) -> void:
		idx.append(a); idx.append(b); idx.append(c)
		idx.append(a); idx.append(c); idx.append(d)

	func arrays() -> Array:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_NORMAL] = n
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		arr[Mesh.ARRAY_COLOR] = col
		arr[Mesh.ARRAY_INDEX] = idx
		if cu.size() == v.size() * 4 and cu.size() > 0:
			arr[Mesh.ARRAY_CUSTOM0] = cu
		return arr

## A tile's job: inputs copied in on the main thread, outputs read back there once it's done.
class Job:
	var ij: Vector2i
	var bufs := {}                 # type name -> PackedFloat32Array of every piece in the tile
	var heights := PackedFloat32Array()
	var hn := 257
	var hres := 2.0
	var half := 256.0
	var task := -1
	var twigs := false             # build photo twig cards (the sprig atlases are there)
	var lite := false              # Settings.lite: no near (detailed) version
	var out := {}                  # type name -> [[near arrays or null, far arrays or null] x 4 cells]
	var stats := {}
	# HD-2D pixel hedgerows (hd_*): inputs copied in on the main thread
	var hd := false
	var hd_h := 1.0
	var cards := {}                # card kind -> [PackedFloat32Array(x, y, w, h, hazel)] (hedge_art.json)
	var rs := PackedFloat32Array() # route samples near the tile (tile-local): x, z, half width, dir x, dir z,
	                               # paved reach left, right (0 = no pavement / footway on that side)
	var rgrid := {}                # Vector2i (12 m cells) -> PackedInt32Array of samples (made in run())
	var arm_polys: Array = []      # side roads' outlines (tile-local PackedVector2Array)
	var circles := PackedFloat32Array()   # junction boxes, roundabouts, turning loops: x, z, r (tile-local)

	func run() -> void:
		var t0 := Time.get_ticks_usec()
		if hd:
			for i in rs.size() / 7:
				var key := Vector2i(floori(rs[i * 7] / 12.0), floori(rs[i * 7 + 1] / 12.0))
				if not rgrid.has(key):
					rgrid[key] = PackedInt32Array()
				var cellv: PackedInt32Array = rgrid[key]
				cellv.append(i)
				rgrid[key] = cellv
		for t in bufs:
			out[t] = HedgeBuild.new(self, t == "hedge_low").build(bufs[t])
		# The meshes are made here too (owner, 20 Nov 2026, smoothness): packing ~100k-triangle arrays into
		# a mesh took 3-40 ms per finished tile on the main thread (Scatter._finish_hedges). The rendering
		# server is thread-safe (project thread model "Safe", the default), so a worker may create them.
		for t in out:
			for k in (out[t] as Array).size():
				var pair: Array = out[t][k]
				for lod in pair.size():
					if pair[lod] != null:
						var mesh := ArrayMesh.new()
						var arr: Array = pair[lod]
						var flags := 0
						if arr[Mesh.ARRAY_CUSTOM0] != null:
							flags = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
						mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, flags)
						if hd:
							# HD cards are stored at their feet and opened up in the vertex shader
							mesh.custom_aabb = mesh.get_aabb().grow(1.3)
						pair[lod] = mesh
		stats["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
		stats["hd"] = hd

	func ground(x: float, z: float) -> float:
		var fx := clampf(x / hres, 0.0, hn - 1.001)
		var fz := clampf(z / hres, 0.0, hn - 1.001)
		var x0 := int(fx)
		var z0 := int(fz)
		var tx := fx - x0
		var tz := fz - z0
		var a := lerpf(heights[z0 * hn + x0], heights[z0 * hn + x0 + 1], tx)
		var b := lerpf(heights[(z0 + 1) * hn + x0], heights[(z0 + 1) * hn + x0 + 1], tx)
		return lerpf(a, b, tz)

## Start building a tile's hedges in the background. bufs: type -> pieces (tile-local).
static func start(world: WorldData, ij: Vector2i, bufs: Dictionary) -> Job:
	var job := Job.new()
	job.ij = ij
	job.bufs = bufs
	job.heights = world.load_tile_heights(ij)
	job.hn = world.hi_n
	job.hres = world.hi_res
	job.half = world.tile_size * 0.5
	job.twigs = twigs_available()
	job.lite = true        # HD-2D: one painted body per hedge, no photo sprigs
	if hd and hd_available():
		job.hd = true      # ... or the pixel hedgerows: near version (body + cards + foot) and far body
		job.lite = false
		job.hd_h = hd_h
		job.cards = hd_art()
		_hd_roads(world, ij, job)
	if job.heights.size() != job.hn * job.hn:
		job.heights = PackedFloat32Array()
	job.task = WorkerThreadPool.add_task(job.run, false, "hedges %s" % ij)
	return job

## Build normal HD-2D pixel hedges synchronously from world-space 16-float piece buffers (same format
## as Scatter's hedge MultiMesh: basis X = segment vector, Y = height, Z = depth, origin = midpoint).
## Used by segment_signs.gd so roundabout perimeter & central-island hedges use the exact same
## HD-2D pixel hedge shader, ragged leaf cards, foot plants, and seasonal palette as roadside hedges.
static func build_world_hedges(world: WorldData, type_name: String, world_buf: PackedFloat32Array, y_offset := 0.0) -> Array:
	var nodes: Array = []
	if world_buf.size() < 16 or not (hd and hd_available()):
		return nodes
	var ts := world.tile_size
	var by_tile := {}
	for i in world_buf.size() / 16:
		var o := i * 16
		var wx := world_buf[o + 3]
		var wz := world_buf[o + 11]
		var ij := Vector2i(floori(wx / ts), floori(wz / ts))
		if not by_tile.has(ij):
			by_tile[ij] = PackedFloat32Array()
		var tb: PackedFloat32Array = by_tile[ij]
		var ox := ij.x * ts
		var oz := ij.y * ts
		for k in 16:
			var v := world_buf[o + k]
			if k == 3:
				v -= ox
			elif k == 11:
				v -= oz
			tb.append(v)
		by_tile[ij] = tb
	var mat := material(type_name == "hedge_low")
	for ij: Vector2i in by_tile:
		var job := Job.new()
		job.ij = ij
		job.bufs = {type_name: by_tile[ij]}
		job.heights = world.load_tile_heights(ij)
		job.hn = world.hi_n
		job.hres = world.hi_res
		job.half = ts * 0.5
		job.hd = true
		job.lite = false
		job.hd_h = hd_h
		job.cards = hd_art()
		_hd_roads(world, ij, job)
		if job.heights.size() != job.hn * job.hn:
			job.heights = PackedFloat32Array()
		job.run()
		var ox := ij.x * ts
		var oz := ij.y * ts
		for pair in job.out.get(type_name, []):
			var mesh: Mesh = pair[0] if pair[0] != null else pair[1]
			if mesh == null:
				continue
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.material_override = mat
			mi.position = Vector3(ox, y_offset, oz)
			nodes.append(mi)
	return nodes

## (HD-2D) What the foot plants must keep off, copied for the worker in the tile's own coordinates: the route's
## samples (with how far a pavement or footway reaches on either side), the side roads' outlines, and the circles of
## junction boxes, roundabouts and turning loops.
static func _hd_roads(world: WorldData, ij: Vector2i, job: Job) -> void:
	var ts := world.tile_size
	var ox := ij.x * ts
	var oz := ij.y * ts
	var mg := 30.0
	var st := WorldData.ROUTE_STRIDE
	var n := world.route_n
	for i in n:
		var b := i * st
		var x := world.route[b]
		var z := world.route[b + 2]
		if x < ox - mg or x > ox + ts + mg or z < oz - mg or z > oz + ts + mg:
			continue
		var j := mini(i + 1, n - 1) * st
		var k := maxi(i - 1, 0) * st
		var d := Vector2(world.route[j] - world.route[k], world.route[j + 2] - world.route[k + 2]).normalized()
		var s := world.route[b + 7]
		var hw := world.route[b + 4]
		var reach := [0.0, 0.0]
		for q in 2:
			var side := -1.0 if q == 0 else 1.0
			var paved := world.zone_at(s, side) == WorldData.ZONE_TOWN
			for f in world.footways:
				if float(f[2]) == side and float(f[0]) <= s and s <= float(f[1]):
					paved = true
			if paved:
				reach[q] = hw + WorldData.PAVE_W + world.verge_at(s, side) + 0.5
		job.rs.append_array(PackedFloat32Array([x - ox, z - oz, hw, d.x, d.y, reach[0], reach[1]]))
	var rect := Rect2(ox - 5.0, oz - 5.0, ts + 10.0, ts + 10.0)
	for a in world._arm_polys:
		if not (a["rect"] as Rect2).intersects(rect):
			continue
		var poly := PackedVector2Array()
		for p in (a["poly"] as PackedVector2Array):
			poly.append(p - Vector2(ox, oz))
		job.arm_polys.append(poly)
	for bx in world.junction_boxes:
		job.circles.append_array(PackedFloat32Array([float(bx["x"]) - ox, float(bx["z"]) - oz, float(bx["r"]) + 1.0]))
	for t in world.turnarounds:
		job.circles.append_array(PackedFloat32Array([float(t["x"]) - ox, float(t["z"]) - oz, float(t["r"]) + 4.0]))
	for rb in world.roundabouts:
		# the ring's road and verge only (owner's rule 3: hedges follow right round it, plants too)
		job.circles.append_array(PackedFloat32Array([float(rb["x"]) - ox, float(rb["z"]) - oz, float(rb["r"]) + 4.6]))

static func done(job: Job) -> bool:
	if not WorkerThreadPool.is_task_completed(job.task):
		return false
	WorkerThreadPool.wait_for_task_completion(job.task)
	return true

## One type's build within a job.
class HedgeBuild:
	var job: Job
	var low := false
	var near: Array = []
	var far: Array = []
	var rng := RandomNumberGenerator.new()
	var prof_near: Array      # [unit points, unit normals, e] cached per exponent
	var _prof_cache := {}

	func _init(j: Job, is_low: bool) -> void:
		job = j
		low = is_low
		for k in 4:
			near.append(Buf.new())
			far.append(Buf.new())

	func build(buf: PackedFloat32Array) -> Array:
		var n := buf.size() / 16
		var A := PackedVector3Array()
		var B := PackedVector3Array()
		var H := PackedFloat32Array()
		var W := PackedFloat32Array()
		var T := PackedFloat32Array()
		A.resize(n); B.resize(n); H.resize(n); W.resize(n); T.resize(n)
		for i in n:
			var o := i * 16
			var X := Vector3(buf[o], buf[o + 4], buf[o + 8])
			var O := Vector3(buf[o + 3], buf[o + 7], buf[o + 11])
			A[i] = O - X * 0.5
			B[i] = O + X * 0.5
			H[i] = Vector3(buf[o + 1], buf[o + 5], buf[o + 9]).length()
			W[i] = Vector3(buf[o + 2], buf[o + 6], buf[o + 10]).length()
			T[i] = buf[o + 12]
		# join pieces end to start
		var grid := {}
		for i in n:
			var key := Vector2i(floori(A[i].x / 0.5), floori(A[i].z / 0.5))
			if not grid.has(key):
				grid[key] = []
			grid[key].append(i)
		var nxt := PackedInt32Array()
		var has_prev := PackedByteArray()
		nxt.resize(n)
		has_prev.resize(n)
		nxt.fill(-1)
		for i in n:
			var bx := B[i].x
			var bz := B[i].z
			var kx := floori(bx / 0.5)
			var kz := floori(bz / 0.5)
			var dir := Vector2(B[i].x - A[i].x, B[i].z - A[i].z).normalized()
			var best := -1
			var best_score := -9.0
			for dz in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					var key := Vector2i(kx + dx, kz + dz)
					if not grid.has(key):
						continue
					for j in grid[key]:
						if j == i or has_prev[j] == 1:
							continue
						if absf(A[j].x - bx) > JOIN or absf(A[j].z - bz) > JOIN:
							continue
						var dj := Vector2(B[j].x - A[j].x, B[j].z - A[j].z).normalized()
						var sc := dir.dot(dj)       # the straightest continuation
						if sc > best_score:
							best_score = sc
							best = j
			if best >= 0:
				nxt[i] = best
				has_prev[best] = 1
		var used := PackedByteArray()
		used.resize(n)
		var chains := 0
		for pass_ in 2:
			for i in n:
				if used[i] == 1 or (pass_ == 0 and has_prev[i] == 1):
					continue
				var chain := PackedInt32Array()
				var j := i
				while j >= 0 and used[j] == 0:
					used[j] = 1
					chain.append(j)
					j = nxt[j]
				var closed := j == i
				_run(chain, closed, A, B, H, W, T)
				chains += 1
		job.stats["chains"] = int(job.stats.get("chains", 0)) + chains
		job.stats["pieces"] = int(job.stats.get("pieces", 0)) + n
		var res: Array = []
		for k in 4:
			var nb: Buf = near[k]
			var fb: Buf = far[k]
			res.append([nb.arrays() if nb.idx.size() > 0 else null, fb.arrays() if fb.idx.size() > 0 else null])
			job.stats["tris"] = int(job.stats.get("tris", 0)) + (nb.idx.size() + fb.idx.size()) / 3
		return res

	## Unit arch (half width 1, height 1) for exponent e: points and outward normals, the two feet
	## included (they go FOOT under the ground; marked by y < 0).
	func _profile(m: int, e: float) -> Array:
		var key := "%d_%.2f" % [m, e]
		if _prof_cache.has(key):
			return _prof_cache[key]
		var pts := PackedVector2Array()
		var nrm := PackedVector2Array()
		var f := func(th: float) -> Vector2:
			var c := cos(th)
			var s := sin(th)
			return Vector2(signf(c) * pow(absf(c), 2.0 / e), pow(absf(s), 2.0 / e))
		pts.append(Vector2(0.9, -1.0))
		nrm.append(Vector2(1.0, 0.0))
		for j in m + 1:
			var th := PI * float(j) / m
			var p: Vector2 = f.call(th)
			var a: Vector2 = f.call(clampf(th - 0.02, 0.0, PI))
			var b: Vector2 = f.call(clampf(th + 0.02, 0.0, PI))
			var t := (b - a).normalized()
			pts.append(p)
			nrm.append(Vector2(t.y, -t.x))
		pts.append(Vector2(-0.9, -1.0))
		nrm.append(Vector2(-1.0, 0.0))
		var r := [pts, nrm]
		_prof_cache[key] = r
		return r

	func _run(chain: PackedInt32Array, closed: bool, A: PackedVector3Array, B: PackedVector3Array,
			H: PackedFloat32Array, W: PackedFloat32Array, T: PackedFloat32Array) -> void:
		if job.hd:
			_run_hd(chain, closed, A, B, H, W, T)
			return
		var m := chain.size()
		var pts := PackedVector2Array()
		var hs := PackedFloat32Array()
		var ws := PackedFloat32Array()
		var tint := 0.0
		pts.append(Vector2(A[chain[0]].x, A[chain[0]].z))
		hs.append(H[chain[0]] if not closed else (H[chain[0]] + H[chain[m - 1]]) * 0.5)
		ws.append(W[chain[0]] if not closed else (W[chain[0]] + W[chain[m - 1]]) * 0.5)
		for q in m:
			var i := chain[q]
			pts.append(Vector2(B[i].x, B[i].z))
			var last := q == m - 1
			var j := chain[q + 1] if not last else (chain[0] if closed else i)
			hs.append((H[i] + H[j]) * 0.5)
			ws.append((W[i] + W[j]) * 0.5)
			tint += T[i]
		tint /= m
		var cum := PackedFloat32Array([0.0])
		for q in range(1, pts.size()):
			cum.append(cum[q - 1] + pts[q].distance_to(pts[q - 1]))
		var L := cum[cum.size() - 1]
		if L < 0.5:
			return
		rng.seed = hash(Vector2i(roundi(pts[0].x * 10.0), roundi(pts[0].y * 10.0))) ^ hash(job.ij)
		var mean_w := 0.0
		for w in ws:
			mean_w += w
		mean_w /= ws.size()
		var trim := clampf((1.9 - mean_w) / 0.6, 0.0, 1.0)
		var e := 5.0 if low else lerpf(3.0, 3.6, trim)       # squarer than an oval: upright sides
		var amp := 0.035 if low else lerpf(0.42, 0.28, trim)
		var col := Color(tint, tint, tint, amp / 0.5)
		for lod in ([1] if job.lite else [0, 1]):    # the lite build makes only the far version
			var step := NEAR_STEP if lod == 0 else FAR_STEP
			var pm := NEAR_PROFILE if lod == 0 else FAR_PROFILE
			var prof: Array = _profile(pm, e)
			# ring positions along the run (metres), with rounded caps beyond open ends
			var ss := PackedFloat32Array()
			var caps := PackedFloat32Array()     # profile scale for cap rings (1 elsewhere)
			var cn := maxi(1, ceili(L / step))
			if not closed:
				for f in ([0.9, 0.62, 0.3] if lod == 0 else [0.8, 0.4]):
					ss.append(-f * 0.55 * ws[0] * 0.5 * 1.6)
					caps.append(maxf(sqrt(1.0 - f * f), 0.18))
			for q in cn + 1:
				ss.append(L * float(q) / cn)
				caps.append(1.0)
			if not closed:
				for f in ([0.3, 0.62, 0.9] if lod == 0 else [0.4, 0.8]):
					ss.append(L + f * 0.55 * ws[ws.size() - 1] * 0.5 * 1.6)
					caps.append(maxf(sqrt(1.0 - f * f), 0.18))
			var rings: Array = []      # per ring: [centre(Vector3), side(Vector3), half width, height, s, cell]
			for q in ss.size():
				var s := ss[q]
				var c := _at(pts, cum, L, s, closed)
				var ca := _at(pts, cum, L, s - TANGENT_REACH, closed)
				var cb := _at(pts, cum, L, s + TANGENT_REACH, closed)
				var tg := (cb - ca).normalized()
				if tg.length_squared() < 0.5:
					tg = (pts[pts.size() - 1] - pts[0]).normalized()
				var side := Vector3(-tg.y, 0.0, tg.x)
				var k := _frac(cum, clampf(s, 0.0, L))
				var h := lerpf(hs[k[0]], hs[k[1]], k[2])
				var w := lerpf(ws[k[0]], ws[k[1]], k[2])
				var gy := job.ground(c.x, c.y) if job.heights.size() > 0 else 0.0
				var cell := (1 if c.x >= job.half else 0) + (2 if c.y >= job.half else 0)
				rings.append([Vector3(c.x, gy, c.y), side, w * 0.5 * caps[q], h * caps[q], s, cell])
			_sweep(rings, prof, col, lod == 0)

	## Emit the core between consecutive rings, each segment into the cell of its first ring; ring
	## vertices are shared within a cell.
	func _sweep(rings: Array, prof: Array, col: Color, detail: bool) -> void:
		var bufs: Array = near if detail else far
		var upts: PackedVector2Array = prof[0]
		var unrm: PackedVector2Array = prof[1]
		var np := upts.size()
		var placed := {}     # "ring index:cell" -> first vertex index
		for q in rings.size() - 1:
			var cell: int = rings[q][5]
			var b: Buf = bufs[cell]
			for layer in (SHELLS.size() + 1 if detail and not job.twigs else 1):
				var v0 := _ring(b, rings, q, cell, upts, unrm, col, placed, detail, layer)
				var v1 := _ring(b, rings, q + 1, cell, upts, unrm, col, placed, detail, layer)
				for j in np - 1:
					b.quad(v0 + j, v1 + j, v1 + j + 1, v0 + j + 1)
			if detail and job.twigs:
				_twigs(b, rings[q], rings[q + 1], upts, unrm, col)
			elif detail:
				_cards(b, rings[q], rings[q + 1], upts, unrm, col)
				_sprays(b, rings[q], rings[q + 1], upts, unrm, col)

	func _ring(b: Buf, rings: Array, q: int, cell: int, upts: PackedVector2Array, unrm: PackedVector2Array,
			col: Color, placed: Dictionary, inset: bool, layer := 0) -> int:
		var key := (q * 4 + cell) * 8 + layer
		if placed.has(key):
			return placed[key]
		var r: Array = rings[q]
		var c: Vector3 = r[0]
		var side: Vector3 = r[1]
		var a: float = r[2]
		var h: float = r[3]
		var s: float = r[4]
		var uv2x := 0.45
		if inset:
			# near mesh: layer 0 is the dark inside, layers 1.. the leaf shells out to the surface
			var k := 0.35 if low else 1.0
			var ins: float = CORE_INSET * k if layer == 0 else float(SHELLS[layer - 1]) * k
			a = maxf(a - ins, a * 0.55)
			h = maxf(h - ins, h * 0.75)
			uv2x = 0.2 if layer == 0 else 3.0 + float(layer) / SHELLS.size() * 0.98
		var first := b.v.size()
		var arc := 0.0
		var prev := Vector2.ZERO
		for j in upts.size():
			var u := upts[j]
			var y := u.y * h if u.y >= 0.0 else -FOOT
			var p2 := Vector2(u.x * a, y)
			if j > 0:
				arc += p2.distance_to(prev)
			prev = p2
			var nn := Vector2(unrm[j].x / maxf(a, 0.05), unrm[j].y / maxf(h, 0.05)).normalized()
			var p := c + side * p2.x + Vector3(0.0, p2.y, 0.0)
			var nr := side * nn.x + Vector3(0.0, nn.y, 0.0)
			b.add(p, nr, Vector2(s, arc), Vector2(uv2x, clampf(y / maxf(h, 0.1), 0.0, 1.0)), col)
		placed[key] = first
		return first

	## Photo sprigs between two rings: the hedge's whole visible surface. Each is one quad showing one
	## sprig of an atlas (UV2.x = 4 + random for hawthorn, 5 + random for hazel; the fraction picks the
	## sprig and its mirror), its base 45-70% of its length inside the hedge, so the face is a mass of
	## overlapping shoots with their own shadows between and the outline is ragged shoots against the
	## sky. Hazel comes in patches a few metres long; garden hedges are all the oval-leaved atlas.
	func _twigs(b: Buf, r0: Array, r1: Array, upts: PackedVector2Array, unrm: PackedVector2Array, col: Color) -> void:
		var a := (float(r0[2]) + float(r1[2])) * 0.5
		var h := (float(r0[3]) + float(r1[3])) * 0.5
		var c0: Vector3 = r0[0]
		var c1: Vector3 = r1[0]
		var seg := Vector2(c1.x - c0.x, c1.z - c0.z).length()
		var trim := 1.0 if low else clampf((1.9 - a * 2.0) / 0.6, 0.0, 1.0)
		var count := int((2.0 * h + 2.0 * a) * seg * TWIG_DENSITY * (1.5 if low else 1.0) + rng.randf())
		var np := upts.size()
		var wx := (c0.x + c1.x) * 0.5 + job.ij.x * job.half * 2.0
		var wz := (c0.z + c1.z) * 0.5 + job.ij.y * job.half * 2.0
		var hazel := low or sin(wx * 0.13) + sin(wz * 0.17 + 1.3) + sin((wx + wz) * 0.05) > 1.15
		# spread evenly over the face by distance round the arch (its points bunch at the top corners,
		# which left the upright sides thin)
		var arc := PackedFloat32Array([0.0])
		for j in range(2, np - 1):
			arc.append(arc[arc.size() - 1] + Vector2((upts[j].x - upts[j - 1].x) * a, (upts[j].y - upts[j - 1].y) * h).length())
		var arc_len := arc[arc.size() - 1]
		# untrimmed hedgerows also throw long shoots up out of the top
		var shoots := 0 if low else int(seg * 2.2 * (1.0 - trim) + rng.randf())
		for _k in count + shoots:
			var shoot := _k >= count
			var t := rng.randf()
			var target := rng.randf() * arc_len if not shoot else arc_len * rng.randf_range(0.36, 0.64)
			var j0 := 1
			while j0 < np - 3 and arc[j0] < target:
				j0 += 1
			var fr := clampf((target - arc[j0 - 1]) / maxf(arc[j0] - arc[j0 - 1], 0.001), 0.0, 1.0)
			var u := upts[j0].lerp(upts[j0 + 1], fr)
			var un := unrm[j0].lerp(unrm[j0 + 1], fr)
			var cc := c0.lerp(c1, t)
			var side: Vector3 = (r0[1] as Vector3).lerp(r1[1] as Vector3, t).normalized()
			var nn2 := Vector2(un.x / maxf(a, 0.05), un.y / maxf(h, 0.05)).normalized()
			var nrm := (side * nn2.x + Vector3(0.0, nn2.y, 0.0)).normalized()
			var rnd3 := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
			# shoots grow out and up; flail-trimmed and garden hedges keep them short and closer to the face
			var d := (nrm * 0.8 + Vector3.UP * lerpf(0.6, 0.35, trim) + rnd3 * lerpf(0.5, 0.3, trim)).normalized()
			var length := rng.randf_range(0.5, 0.8) * (0.5 if low else lerpf(1.0, 0.78, trim))
			var surf := cc + side * (u.x * a) + Vector3(0.0, u.y * h, 0.0)
			var sink := rng.randf_range(0.45, 0.7)
			if shoot:
				d = (Vector3.UP + rnd3 * 0.3 + nrm * 0.1).normalized()
				length = rng.randf_range(0.7, 0.95)
				sink = rng.randf_range(0.15, 0.4)
			var base := surf - d * length * sink
			if base.y < cc.y + 0.03:
				base.y = cc.y + 0.03
			var wa := d.cross(rnd3).normalized()
			if wa.length_squared() < 0.5:
				wa = d.cross(Vector3.RIGHT).normalized()
			var face := wa.cross(d).normalized()
			if face.dot(nrm) < 0.0:
				face = -face
			var ln := (nrm * 0.55 + face * 0.45).normalized()
			var kind := (5.0 if hazel else 4.0) + rng.randf() * 0.999
			var hy := clampf(u.y, 0.0, 1.0)
			var p0 := base - wa * length * 0.5
			var p1 := base + wa * length * 0.5
			var first := b.v.size()
			b.add(p0, ln, Vector2(0, 1), Vector2(kind, hy), col)
			b.add(p1, ln, Vector2(1, 1), Vector2(kind, hy), col)
			b.add(p1 + d * length, ln, Vector2(1, 0), Vector2(kind, hy), col)
			b.add(p0 + d * length, ln, Vector2(0, 0), Vector2(kind, hy), col)
			b.quad(first, first + 1, first + 2, first + 3)

	## Leaf clumps between two rings (owner, 15 Nov 2026: "hedges are rough like tree canopies"): the
	## hedge's visible surface is built like a tree crown, from overlapping cut-out clumps of leaves
	## (hedge_clusters.png) at different depths and all angles, so the outline is ragged and the face
	## is lumpy with dark gaps; the (inset, dark) core behind them only stops you seeing through.
	func _cards(b: Buf, r0: Array, r1: Array, upts: PackedVector2Array, unrm: PackedVector2Array, col: Color) -> void:
		var a := (float(r0[2]) + float(r1[2])) * 0.5
		var h := (float(r0[3]) + float(r1[3])) * 0.5
		var c0: Vector3 = r0[0]
		var c1: Vector3 = r1[0]
		var seg := Vector2(c1.x - c0.x, c1.z - c0.z).length()
		var perim := 2.0 * h + 2.0 * a
		var trim := 1.0 if low else clampf((1.9 - a * 2.0) / 0.6, 0.0, 1.0) * 0.5
		var count := int(perim * seg * CLUMP_DENSITY * (0.8 if low else 1.0) + rng.randf())
		var np := upts.size()
		for _k in count:
			var t := rng.randf()
			var fj := rng.randf_range(1.15, float(np - 2) - 0.15)      # along the arch, feet excluded
			var j0 := int(fj)
			var fr := fj - j0
			var u := upts[j0].lerp(upts[j0 + 1], fr)
			if u.y < 0.06:
				continue
			var un := unrm[j0].lerp(unrm[j0 + 1], fr)
			var cc := c0.lerp(c1, t)
			var side: Vector3 = (r0[1] as Vector3).lerp(r1[1] as Vector3, t).normalized()
			var nn2 := Vector2(un.x / maxf(a, 0.05), un.y / maxf(h, 0.05)).normalized()
			var nrm := (side * nn2.x + Vector3(0.0, nn2.y, 0.0)).normalized()
			var sz := rng.randf_range(0.45, 0.85) * (0.6 if low else lerpf(1.0, 0.8, trim))   # small: leaves ~4 cm
			# some clumps sit deep, most on the surface, some stand well out
			var depth := rng.randf_range(-0.05, 0.28) * (0.4 if low else 1.0)   # on and just proud of the shells: the ragged outline
			var p := cc + side * (u.x * a) + Vector3(0.0, u.y * h, 0.0) + nrm * depth
			if p.y - cc.y < sz * 0.25:
				p.y = cc.y + sz * 0.25
			# crown centre for shading: the hedge's middle line at 40% of its height
			var axis := cc + Vector3(0.0, h * 0.4, 0.0)
			var rnd := 1.0 + rng.randf() * 0.9
			var hy := clampf((p.y - cc.y) / maxf(h, 0.1), 0.0, 1.0)
			var rnd3 := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
			# crossed pair of cards, facing anywhere around the outward direction
			var nn := (nrm + rnd3 * 0.9).normalized()
			var ref := Vector3.UP if absf(nn.y) < 0.85 else Vector3.RIGHT
			var t1 := nn.cross(ref).normalized()
			var up_ := nn.cross(t1).normalized()
			if up_.y < 0.0:
				up_ = -up_
			t1 = up_.cross(nn).normalized()
			for cross_ in 2:
				var w1 := t1 if cross_ == 0 else (t1 + nn).normalized()
				var hz := sz * 0.5
				var corners := [p - w1 * hz + up_ * hz, p + w1 * hz + up_ * hz, p + w1 * hz - up_ * hz, p - w1 * hz - up_ * hz]
				var first := b.v.size()
				for q in 4:
					var cp: Vector3 = corners[q]
					# shaded like a crown: normals point out from the hedge's middle, not the card's way
					var ln := ((cp - axis).normalized() * 0.8 + nrm * 0.2).normalized()
					b.add(cp, ln, CARD_UV[q], Vector2(rnd, hy), col)
				b.quad(first, first + 1, first + 2, first + 3)

	## Sprigs (owner, 15 Nov 2026, with a photo of an untrimmed hedgerow: "more bushy! they are still too
	## smooth"): cut-out twigs with leaves (hedge_sprays.png) growing out of the surface like branches,
	## base inside the hedge, pointing out and up; untrimmed hedges also get tall crossed shoots out of
	## the top. Trimmed hedges get a few short ones, garden hedges none.
	func _sprays(b: Buf, r0: Array, r1: Array, upts: PackedVector2Array, unrm: PackedVector2Array, col: Color) -> void:
		if low:
			return
		var a := (float(r0[2]) + float(r1[2])) * 0.5
		var h := (float(r0[3]) + float(r1[3])) * 0.5
		var c0: Vector3 = r0[0]
		var c1: Vector3 = r1[0]
		var seg := Vector2(c1.x - c0.x, c1.z - c0.z).length()
		var trim := clampf((1.9 - a * 2.0) / 0.6, 0.0, 1.0)
		var wild := 1.0 - trim * 0.4      # trimmed hedgerows are still shaggy, only less so
		var np := upts.size()
		var count := int((2.0 * h + 2.0 * a) * seg * SPRAY_DENSITY * wild + rng.randf())
		var shoots := int(seg * SHOOTS_PER_M * (1.0 - trim * 0.55) + rng.randf())
		for k in count + shoots:
			var top := k >= count
			var t := rng.randf()
			var fj := rng.randf_range(float(np) * 0.5 - 1.6, float(np) * 0.5 + 0.6) if top else rng.randf_range(1.6, float(np - 2) - 0.6)
			var j0 := clampi(int(fj), 1, np - 3)
			var fr := clampf(fj - j0, 0.0, 1.0)
			var u := upts[j0].lerp(upts[j0 + 1], fr)
			if u.y * h < 0.35:
				continue
			var un := unrm[j0].lerp(unrm[j0 + 1], fr)
			var cc := c0.lerp(c1, t)
			var side: Vector3 = (r0[1] as Vector3).lerp(r1[1] as Vector3, t).normalized()
			var nn2 := Vector2(un.x / maxf(a, 0.05), un.y / maxf(h, 0.05)).normalized()
			var nrm := (side * nn2.x + Vector3(0.0, nn2.y, 0.0)).normalized()
			var rnd3 := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
			var d: Vector3
			var length: float
			if top:
				d = (Vector3.UP + rnd3 * 0.38 + nrm * 0.15).normalized()
				length = rng.randf_range(0.8, 1.7) * wild
			else:
				d = (nrm + Vector3.UP * 0.35 + rnd3 * 0.45).normalized()
				length = rng.randf_range(0.6, 1.1) * lerpf(1.0, 0.75, trim)
			var base := cc + side * (u.x * a) + Vector3(0.0, u.y * h, 0.0) - d * length * (0.2 if top else 0.35)
			var wa := d.cross(rnd3.normalized()).normalized()
			if wa.length_squared() < 0.5:
				wa = d.cross(Vector3.RIGHT).normalized()
			var width := length * 0.85
			var ln := (nrm * 0.65 + d * 0.35).normalized()
			var rnd := 2.0 + rng.randf() * 0.9
			var hy := clampf(u.y, 0.0, 1.0)
			for cross_ in (2 if top else 1):
				var w2 := wa if cross_ == 0 else d.cross(wa).normalized()
				var p0 := base - w2 * width * 0.5
				var p1 := base + w2 * width * 0.5
				var first := b.v.size()
				b.add(p0, ln, Vector2(0, 1), Vector2(rnd, hy), col)
				b.add(p1, ln, Vector2(1, 1), Vector2(rnd, hy), col)
				b.add(p1 + d * length, ln, Vector2(1, 0), Vector2(rnd, minf(hy + 0.2, 1.0)), col)
				b.add(p0 + d * length, ln, Vector2(0, 0), Vector2(rnd, minf(hy + 0.2, 1.0)), col)
				b.quad(first, first + 1, first + 2, first + 3)

	# ---------------------------------------------------------------- HD-2D pixel hedgerows
	const K_LEAF := 0.0       # card kinds (CUSTOM0.z; hd_hedge.gdshader)
	const K_PRIVET := 1.0
	const K_GRASS := 2.0
	const K_NETTLE := 3.0
	const K_UMBEL := 4.0
	const K_BRAMBLE := 5.0
	const K_FLOWERS := 6.0
	const K_SPRAY := 7.0
	var _arm_rects: Array = []

	## A run as a pixel-art hedgerow: the near version is a finer body with an uneven top, the cards on it and the
	## plants along its feet; the far version the body alone (the shader shows the tile's mean colour once a texel is
	## under a pixel, so it reads as the same hedge without shimmer).
	func _run_hd(chain: PackedInt32Array, closed: bool, A: PackedVector3Array, B: PackedVector3Array,
			H: PackedFloat32Array, W: PackedFloat32Array, T: PackedFloat32Array) -> void:
		var m := chain.size()
		var pts := PackedVector2Array()
		var hs := PackedFloat32Array()
		var ws := PackedFloat32Array()
		var tint := 0.0
		pts.append(Vector2(A[chain[0]].x, A[chain[0]].z))
		hs.append(H[chain[0]] if not closed else (H[chain[0]] + H[chain[m - 1]]) * 0.5)
		ws.append(W[chain[0]] if not closed else (W[chain[0]] + W[chain[m - 1]]) * 0.5)
		for q in m:
			var i := chain[q]
			pts.append(Vector2(B[i].x, B[i].z))
			var last := q == m - 1
			var j := chain[q + 1] if not last else (chain[0] if closed else i)
			hs.append((H[i] + H[j]) * 0.5)
			ws.append((W[i] + W[j]) * 0.5)
			tint += T[i]
		tint /= m
		var cum := PackedFloat32Array([0.0])
		for q in range(1, pts.size()):
			cum.append(cum[q - 1] + pts[q].distance_to(pts[q - 1]))
		var L := cum[cum.size() - 1]
		if L < 0.5:
			return
		rng.seed = hash(Vector2i(roundi(pts[0].x * 10.0), roundi(pts[0].y * 10.0))) ^ hash(job.ij)
		var mean_w := 0.0
		for w in ws:
			mean_w += w
		mean_w /= ws.size()
		var mid_pt := pts[pts.size() / 2]
		var wild := 0.0 if low else _narrow_wild(mid_pt.x, mid_pt.y)
		var trim := clampf((1.9 - mean_w) / 0.6, 0.0, 1.0) * (1.0 - wild)
		var f := lerpf(job.hd_h, 1.15, wild)
		var h_lo := lerpf(HD_LO, 2.05, wild)
		var h_hi := lerpf(HD_HI, 2.95, wild)
		if not low and (f < 0.999 or wild > 0.01):
			for q in hs.size():
				hs[q] = clampf(hs[q] * f, h_lo, h_hi)
				ws[q] *= (0.85 + 0.15 * minf(f, 1.0)) * lerpf(1.0, 1.28, wild)
		var e := 5.0 if low else lerpf(3.0, 3.8, trim)
		var amp := 0.03 if low else (lerpf(0.26, 0.14, trim) + 0.16 * wild)
		var col := Color(tint, 1.0 if low else 0.0, trim, minf(amp / 0.5, 1.0))
		var rough := 0.04 if low else (lerpf(0.22, 0.08, trim) + 0.16 * wild) # how uneven the top is (share of the height)
		var wox := job.ij.x * job.half * 2.0
		var woz := job.ij.y * job.half * 2.0
		for lod in [0, 1]:
			var step := HD_STEP if lod == 0 else FAR_STEP
			var pm := NEAR_PROFILE if lod == 0 else FAR_PROFILE
			var prof: Array = _profile(pm, e)
			var ss := PackedFloat32Array()
			var caps := PackedFloat32Array()
			var cn := maxi(1, ceili(L / step))
			if not closed:
				for fc in ([0.9, 0.62, 0.3] if lod == 0 else [0.8, 0.4]):
					ss.append(-float(fc) * 0.55 * ws[0] * 0.5 * 1.6)
					caps.append(maxf(sqrt(1.0 - float(fc) * float(fc)), 0.18))
			for q in cn + 1:
				ss.append(L * float(q) / cn)
				caps.append(1.0)
			if not closed:
				for fc in ([0.3, 0.62, 0.9] if lod == 0 else [0.4, 0.8]):
					ss.append(L + float(fc) * 0.55 * ws[ws.size() - 1] * 0.5 * 1.6)
					caps.append(maxf(sqrt(1.0 - float(fc) * float(fc)), 0.18))
			var rings: Array = []
			for q in ss.size():
				var s := ss[q]
				var c := _at(pts, cum, L, s, closed)
				var ca := _at(pts, cum, L, s - TANGENT_REACH, closed)
				var cb := _at(pts, cum, L, s + TANGENT_REACH, closed)
				var tg := (cb - ca).normalized()
				if tg.length_squared() < 0.5:
					tg = (pts[pts.size() - 1] - pts[0]).normalized()
				var side := Vector3(-tg.y, 0.0, tg.x)
				var k := _frac(cum, clampf(s, 0.0, L))
				var h := lerpf(hs[k[0]], hs[k[1]], k[2])
				var w := lerpf(ws[k[0]], ws[k[1]], k[2])
				# an uneven, lumpy top (world-space noise, so it carries on across tiles and the far version agrees)
				h *= 1.0 + rough * (0.65 * _vn2((c.x + wox) / 2.3, (c.y + woz) / 2.3) + 0.35 * _vn2((c.x + wox) / 0.9 + 17.0, (c.y + woz) / 0.9))
				var gy := job.ground(c.x, c.y) if job.heights.size() > 0 else 0.0
				var cell := (1 if c.x >= job.half else 0) + (2 if c.y >= job.half else 0)
				rings.append([Vector3(c.x, gy, c.y), side, w * 0.5 * caps[q], h * caps[q], s, cell])
			_sweep_hd(rings, prof, col, lod == 0)
			if lod == 0:
				for q in rings.size() - 1:
					_hd_cards(rings[q], rings[q + 1], e, col, trim)
					if not low:
						_hd_foot(rings[q], rings[q + 1], col)

	func _sweep_hd(rings: Array, prof: Array, col: Color, detail: bool) -> void:
		var bufs: Array = near if detail else far
		var upts: PackedVector2Array = prof[0]
		var unrm: PackedVector2Array = prof[1]
		var np := upts.size()
		var placed := {}
		for q in rings.size() - 1:
			var cell: int = rings[q][5]
			var b: Buf = bufs[cell]
			var v0 := _ring_hd(b, rings, q, cell, upts, unrm, col, placed)
			var v1 := _ring_hd(b, rings, q + 1, cell, upts, unrm, col, placed)
			for j in np - 1:
				b.quad(v0 + j, v1 + j, v1 + j + 1, v0 + j + 1)

	func _ring_hd(b: Buf, rings: Array, q: int, cell: int, upts: PackedVector2Array, unrm: PackedVector2Array,
			col: Color, placed: Dictionary) -> int:
		var key := q * 4 + cell
		if placed.has(key):
			return placed[key]
		var r: Array = rings[q]
		var c: Vector3 = r[0]
		var side: Vector3 = r[1]
		var a: float = r[2]
		var h: float = r[3]
		var s: float = r[4]
		var first := b.v.size()
		var arc := 0.0
		var prev := Vector2.ZERO
		for j in upts.size():
			var u := upts[j]
			var y := u.y * h if u.y >= 0.0 else -FOOT
			var p2 := Vector2(u.x * a, y)
			if j > 0:
				arc += p2.distance_to(prev)
			prev = p2
			var nn := Vector2(unrm[j].x / maxf(a, 0.05), unrm[j].y / maxf(h, 0.05)).normalized()
			var p := c + side * p2.x + Vector3(0.0, p2.y, 0.0)
			var nr := side * nn.x + Vector3(0.0, nn.y, 0.0)
			b.add_c(p, nr, Vector2(s, arc), Vector2(0.0, clampf(y / maxf(h, 0.1), 0.0, 1.0)), col, Vector4(0.0, 0.0, -1.0, 0.0))
		placed[key] = first
		return first

	## Cards along the top (clumps and tall shoots, their feet sunk into the body: the ragged, lumpy outline) and on
	## the upper faces (clumps and shoots leaning out) between two rings of the near body.
	func _hd_cards(r0: Array, r1: Array, e: float, col: Color, trim: float) -> void:
		var b: Buf = near[int(r0[5])]
		var a := (float(r0[2]) + float(r1[2])) * 0.5
		var h := (float(r0[3]) + float(r1[3])) * 0.5
		var c0: Vector3 = r0[0]
		var c1: Vector3 = r1[0]
		var seg := Vector2(c1.x - c0.x, c1.z - c0.z).length()
		if seg < 0.01 or h < 0.3:
			return
		var wx := (c0.x + c1.x) * 0.5 + job.ij.x * job.half * 2.0
		var wz := (c0.z + c1.z) * 0.5 + job.ij.y * job.half * 2.0
		var hazel := sin(wx * 0.13) + sin(wz * 0.17 + 1.3) + sin((wx + wz) * 0.05) > 1.15
		var s0: Vector3 = r0[1]
		var s1: Vector3 = r1[1]
		# the hedge as a row of bushes ~1.4 m long: every card is lit from its bush's middle, so each lump has a lit
		# side and a shaded side (the sun's steps fall bush by bush, as in the reference)
		var sa := float(r0[4])
		var sb := float(r1[4])
		var tg := (c1 - c0) / maxf(sb - sa, 0.01)
		var bush := func(t: float) -> Vector3:
			var sx := lerpf(sa, sb, t)
			var bs := (floorf(sx / 1.4) + 0.5) * 1.4
			return c0 + tg * (bs - sa) + Vector3(0.0, h * 0.5, 0.0)
		var wild_boost := 1.0 + (0.55 * clampf((h - HD_HI) / 1.0, 0.0, 1.0) if not low else 0.0)
		var ntop := int(seg * HD_TOP_PER_M * wild_boost * (0.55 if low else lerpf(1.0, 0.8, trim)) + rng.randf())
		for _k in ntop:
			var t := rng.randf()
			var cc := c0.lerp(c1, t)
			var side := s0.lerp(s1, t).normalized()
			var u := rng.randf_range(-0.62, 0.62)
			var yt := pow(maxf(1.0 - pow(absf(u), e), 0.0), 1.0 / e) * h
			var kind := K_LEAF
			var rect: PackedFloat32Array
			if low:
				rect = _pick("privet")
				kind = K_PRIVET
			elif trim > 0.55 and rng.randf() < 0.7:
				rect = _pick("trimmed")
			elif rng.randf() < 0.45 * (1.0 - trim):
				rect = _pick("spray")
				kind = K_SPRAY
			else:
				rect = _pick_clump(hazel)
			var ch := rect[3] / 32.0
			var sink := ch * (rng.randf_range(0.1, 0.3) if kind == K_SPRAY else rng.randf_range(0.35, 0.6))
			if low:
				sink = ch * rng.randf_range(0.5, 0.75)
			var pv := cc + side * (u * a) + Vector3(0.0, yt - sink, 0.0)
			var axis: Vector3 = bush.call(t)
			var nrm := ((pv + Vector3(0.0, ch * 0.5, 0.0) - axis).normalized() + Vector3.UP * 0.3).normalized()
			_card(b, pv, nrm, rect, kind, (pv.y - cc.y) / maxf(h, 0.1), col)
		var nface := seg * HD_FACE_PER_M * wild_boost * (0.45 if low else lerpf(1.0, 0.7, trim))
		for q in 2:
			var sd := -1.0 if q == 0 else 1.0
			var nf := int(nface + rng.randf())
			for _k in nf:
				var t := rng.randf()
				var cc := c0.lerp(c1, t)
				var side := s0.lerp(s1, t).normalized()
				var yf := rng.randf_range(0.25, 0.94)
				var xf := pow(maxf(1.0 - pow(yf, e), 0.0), 1.0 / e)
				var g := Vector2(pow(xf, e - 1.0) / maxf(a, 0.05), pow(yf, e - 1.0) / maxf(h, 0.05)).normalized()
				var outw := side * (sd * g.x) + Vector3(0.0, g.y, 0.0)
				var surf := cc + side * (sd * xf * a) + Vector3(0.0, yf * h, 0.0)
				var kind := K_LEAF
				var rect: PackedFloat32Array
				if low:
					rect = _pick("privet")
					kind = K_PRIVET
				elif trim > 0.55 and rng.randf() < 0.7:
					rect = _pick("trimmed")
				elif yf < 0.45 and rng.randf() < 0.12:
					rect = _pick("bramble")          # brambles climbing through the hedge's lower face
					kind = K_BRAMBLE
				elif rng.randf() < 0.4:
					rect = _pick("side")
				else:
					rect = _pick_clump(hazel)
				var ch := rect[3] / 32.0
				var pv := surf + outw * rng.randf_range(0.0, 0.1) - Vector3(0.0, ch * rng.randf_range(0.4, 0.6), 0.0)
				pv.y = maxf(pv.y, cc.y)
				var axis: Vector3 = bush.call(t)
				var nrm := ((surf - axis).normalized() * 0.75 + outw * 0.25 + Vector3.UP * 0.15).normalized()
				_card(b, pv, nrm, rect, kind, yf, col)

	## Long grass, nettles, cow parsley, brambles and flowers along both feet of the hedge between two rings: fuller
	## on the side that faces a road (the verge), thinner on the field side; none on a road, side road, junction box,
	## roundabout, turning loop or pavement.
	func _hd_foot(r0: Array, r1: Array, col: Color) -> void:
		var b: Buf = near[int(r0[5])]
		var a := (float(r0[2]) + float(r1[2])) * 0.5
		var c0: Vector3 = r0[0]
		var c1: Vector3 = r1[0]
		var seg := Vector2(c1.x - c0.x, c1.z - c0.z).length()
		if seg < 0.01:
			return
		var s0: Vector3 = r0[1]
		var s1: Vector3 = r1[1]
		var wx := (c0.x + c1.x) * 0.5 + job.ij.x * job.half * 2.0
		var wz := (c0.z + c1.z) * 0.5 + job.ij.y * job.half * 2.0
		var nettle_k := _vn2(wx / 5.0, wz / 5.0)
		var umbel_k := _vn2(wx / 7.0 + 31.0, wz / 7.0)
		var cm := c0.lerp(c1, 0.5)
		var sm := s0.lerp(s1, 0.5).normalized()
		for q in 2:
			var sd := -1.0 if q == 0 else 1.0
			var probe := cm + sm * (sd * (a + 3.5))
			var dens := 1.0 if not _road_free(probe.x, probe.z, 3.0) else 0.4
			var specs := [
				[K_GRASS, "grass", 3.0, -0.05, 0.6],
				[K_NETTLE, "nettle", 1.8 if nettle_k > 0.15 else 0.0, 0.0, 0.45],
				[K_UMBEL, "umbel", 0.4 if umbel_k > 0.1 else 0.05, 0.1, 0.7],
				[K_BRAMBLE, "bramble", 0.32, -0.15, 0.25],
				[K_FLOWERS, "flowers", 0.7, 0.15, 0.9],
			]
			for spec in specs:
				var rate: float = spec[2]
				var cnt := int(seg * rate * dens + rng.randf())
				for _k in cnt:
					var t := rng.randf()
					var cc := c0.lerp(c1, t)
					var side := s0.lerp(s1, t).normalized()
					var o := a * 0.9 + rng.randf_range(float(spec[3]), float(spec[4]))
					var pp := cc + side * (sd * o)
					var rect := _pick(String(spec[1]))
					if not _road_free(pp.x, pp.z, rect[2] / 64.0 + 0.2):
						continue
					pp.y = (job.ground(pp.x, pp.z) if job.heights.size() > 0 else cc.y) - 0.03
					var nrm := (side * (sd * 0.35) + Vector3.UP).normalized()
					_card(b, pp, nrm, rect, float(spec[0]), 0.0, col)

	func _card(b: Buf, pv: Vector3, nrm: Vector3, rect: PackedFloat32Array, kind: float, hfrac: float, col: Color) -> void:
		var x0 := rect[0]
		var y0 := rect[1]
		var w := rect[2]
		var hh := rect[3]
		var hw := w / 64.0
		var ht := hh / 32.0
		var rn := rng.randf()
		var u0 := x0
		var u1 := x0 + w
		if kind == K_GRASS and rng.randf() < 0.5:
			u0 = x0 + w
			u1 = x0
		var hy := clampf(hfrac, 0.0, 1.0)
		var first := b.v.size()
		b.add_c(pv, nrm, Vector2(u0, y0 + hh), Vector2(0.0, hy), col, Vector4(-hw, 0.0, kind, rn))
		b.add_c(pv, nrm, Vector2(u1, y0 + hh), Vector2(0.0, hy), col, Vector4(hw, 0.0, kind, rn))
		b.add_c(pv, nrm, Vector2(u1, y0), Vector2(1.0, hy), col, Vector4(hw, ht, kind, rn))
		b.add_c(pv, nrm, Vector2(u0, y0), Vector2(1.0, hy), col, Vector4(-hw, ht, kind, rn))
		b.quad(first, first + 1, first + 2, first + 3)

	func _pick(kind: String) -> PackedFloat32Array:
		var arr: Array = job.cards.get(kind, [])
		if arr.is_empty():
			arr = job.cards.get("clump", [])
		return arr[rng.randi() % arr.size()]

	func _pick_clump(hazel: bool) -> PackedFloat32Array:
		var arr: Array = job.cards.get("clump", [])
		var want := 1.0 if hazel else 0.0
		for _t in 6:
			var r: PackedFloat32Array = arr[rng.randi() % arr.size()]
			if r[4] == want:
				return r
		return arr[rng.randi() % arr.size()]

	## 0..1 wildness factor for rural hedges beside narrow road sections (hw < 3.25 m, no pavement).
	func _narrow_wild(x: float, z: float) -> float:
		var key := Vector2i(floori(x / 12.0), floori(z / 12.0))
		var best_d2 := 196.0   # 14 m max reach from road centreline
		var best_hw := 4.0
		var found := false
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var k2 := Vector2i(key.x + dx, key.y + dz)
				if not job.rgrid.has(k2):
					continue
				var lst: PackedInt32Array = job.rgrid[k2]
				for i in lst:
					var o := i * 7
					var vx := x - job.rs[o]
					var vz := z - job.rs[o + 1]
					var d2 := vx * vx + vz * vz
					if d2 >= best_d2:
						continue
					var pave := job.rs[o + 6] if vx * -job.rs[o + 4] + vz * job.rs[o + 3] > 0.0 else job.rs[o + 5]
					if pave > 0.01:
						continue
					best_d2 = d2
					best_hw = job.rs[o + 2]
					found = true
		if not found:
			return 0.0
		return clampf((3.25 - best_hw) / 1.05, 0.0, 1.0)

	## True where nothing paved is within r of (x, z) (tile-local): the route's carriageway (and any pavement or
	## footway beside it), side roads, junction boxes, roundabouts and turning loops.
	func _road_free(x: float, z: float, r: float) -> bool:
		var key := Vector2i(floori(x / 12.0), floori(z / 12.0))
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var k2 := Vector2i(key.x + dx, key.y + dz)
				if not job.rgrid.has(k2):
					continue
				var lst: PackedInt32Array = job.rgrid[k2]
				for i in lst:
					var o := i * 7
					var vx := x - job.rs[o]
					var vz := z - job.rs[o + 1]
					var reach := job.rs[o + 2] + r + 0.4
					var pave := job.rs[o + 6] if vx * -job.rs[o + 4] + vz * job.rs[o + 3] > 0.0 else job.rs[o + 5]
					if pave > 0.0:
						reach = maxf(reach, pave + r)
					if vx * vx + vz * vz < reach * reach:
						return false
		for q in job.circles.size() / 3:
			var cx := job.circles[q * 3] - x
			var cz := job.circles[q * 3 + 1] - z
			var cr := job.circles[q * 3 + 2] + r
			if cx * cx + cz * cz < cr * cr:
				return false
		if _arm_rects.size() != job.arm_polys.size():
			_arm_rects.clear()
			for poly in job.arm_polys:
				var rc := Rect2((poly as PackedVector2Array)[0], Vector2.ZERO)
				for pt in (poly as PackedVector2Array):
					rc = rc.expand(pt)
				_arm_rects.append(rc.grow(0.5))
		for q in job.arm_polys.size():
			if not (_arm_rects[q] as Rect2).grow(r).has_point(Vector2(x, z)):
				continue
			var poly: PackedVector2Array = job.arm_polys[q]
			for pt in [Vector2(x, z), Vector2(x + r, z), Vector2(x - r, z), Vector2(x, z + r), Vector2(x, z - r)]:
				if Geometry2D.is_point_in_polygon(pt, poly):
					return false
		return true

	## Value noise in -1..1 (smooth, world-space).
	func _vn2(x: float, y: float) -> float:
		var ix := floori(x)
		var iy := floori(y)
		var fx := x - ix
		var fy := y - iy
		fx = fx * fx * (3.0 - 2.0 * fx)
		fy = fy * fy * (3.0 - 2.0 * fy)
		var v := lerpf(lerpf(_h2(ix, iy), _h2(ix + 1, iy), fx), lerpf(_h2(ix, iy + 1), _h2(ix + 1, iy + 1), fx), fy)
		return v * 2.0 - 1.0

	func _h2(x: int, y: int) -> float:
		var hh := (x * 374761393 + y * 668265263) & 0x7fffffff
		hh = ((hh ^ (hh >> 13)) * 1274126177) & 0x7fffffff
		return float(hh & 0xffff) / 65535.0

	## Point at distance s along the polyline (clamped, or wrapped round a closed run).
	func _at(pts: PackedVector2Array, cum: PackedFloat32Array, L: float, s: float, closed: bool) -> Vector2:
		if closed:
			s = fposmod(s, L)
		elif s < 0.0:
			var d0 := (pts[1] - pts[0]).normalized()
			return pts[0] + d0 * s
		elif s > L:
			var d1 := (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()
			return pts[pts.size() - 1] + d1 * (s - L)
		var k := _frac(cum, s)
		return pts[k[0]].lerp(pts[k[1]], k[2])

	func _frac(cum: PackedFloat32Array, s: float) -> Array:
		var lo := 0
		var hi := cum.size() - 1
		while hi - lo > 1:
			var mid := (lo + hi) >> 1
			if cum[mid] <= s:
				lo = mid
			else:
				hi = mid
		var span := cum[hi] - cum[lo]
		return [lo, hi, clampf((s - cum[lo]) / span, 0.0, 1.0) if span > 1e-5 else 0.0]
