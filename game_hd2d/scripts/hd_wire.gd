extends Node
## HD-2D stock fences (owner, 29 Nov 2026, two 360 GIFs: "Add wire fence": weathered square wooden posts, square-mesh
## wire netting about 1 m tall, a barbed top wire, long grass at the foot; and the same fence torn open, used now and
## then like the wall collapses).
##
## The builder's "wire_fence" pieces (box fit: X = the piece end to end, ~3 m; 1.15 m tall) are built per scatter cell
## on a worker thread, the way hd_walls.gd builds walls:
## - a post at every piece end (one per joint): 7 texels square, 0.1 m in the ground to 1.28 m over it;
## - the netting: one strip per piece following the ground every metre (uprights vertical), 34 texels tall from the
##   ground, alpha-cut texel by texel (hd_wire_net.gdshader), fading to a faint grey veil from 28 to 44 m away;
## - the barbed wire at 1.16 m (5 texel rows: strand and X barbs every 10 texels);
## - long grass and flowers along both sides (hd_walls.gd's foot plants), never on a road or in a junction box;
## - torn pieces, about one in BREAK_EVERY (one per 32 m square at most, from the pieces in its middle, both ends
##   joined to other pieces): the torn netting layer centred on the piece and the barbed wire snapped, its ends curled.
## Art: tools/make_wire_pixel_art.py -> assets/textures_hd2d/country/wire_*. Switches: --no-hd-wire (the old fence),
## --no-wire-breaks. Scatter._add_type hands "wire_fence" pieces here. Fork-only file.

const PostShader := preload("res://shaders/hd_wire.gdshader")
const NetShader := preload("res://shaders/hd_wire_net.gdshader")
const HdWalls := preload("res://scripts/hd_walls.gd")

const PPM := 32.0
const POST_W := 7.0 / 32.0
const POST_UP := 41.0 / 32.0     # post top over the ground
const POST_SINK := 0.1
const NET_H := 34.0 / 32.0       # netting strip (tile rows 0..33, row 33 at the ground)
const BARB_Y := 35.0 / 32.0      # barbed strip foot over the ground (5 rows: the strand at its middle, 1.16 m)
const SUB := 1.0
const BREAK_EVERY := 34.0
const BREAK_CELL := 32.0
const FENCE_RANGE := 420.0
const FOOT_NEAR := 70.0

static var enabled := true
static var breaks_on := true
static var _ok := false
static var post_mesh: ArrayMesh = null
static var net_mat: ShaderMaterial = null
static var counts := {"jobs": 0, "pieces": 0, "posts": 0, "breaks": 0}

var jobs: Array = []

static func configure(on: bool, breaks: bool) -> void:
	enabled = on
	breaks_on = breaks

static func active() -> bool:
	return enabled and _ok

static func apply(_lib: MeshLib) -> void:
	if not enabled:
		print("HD wire fences: off (--no-hd-wire): the old fence")
		return
	var dir := Settings.assets_dir().path_join("textures_hd2d/country")
	var ims := []
	for n in ["wire_post.png", "wire_net.png", "wire_barb.png"]:
		var p := dir.path_join(n)
		var im := Image.load_from_file(p) if FileAccess.file_exists(p) else null
		if im == null or im.is_empty():
			print("HD wire fences: no pixel art in %s (tools/make_wire_pixel_art.py): the old fence" % dir)
			return
		im.convert(Image.FORMAT_RGBA8)
		ims.append(ImageTexture.create_from_image(im))
	var pm := ShaderMaterial.new()
	pm.shader = PostShader
	pm.set_shader_parameter("post_tex", ims[0])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	MeshLib._box(st, Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 1.0, 0.5))
	post_mesh = ArrayMesh.new()
	st.commit(post_mesh)
	post_mesh.surface_set_material(0, pm)
	net_mat = ShaderMaterial.new()
	net_mat.shader = NetShader
	net_mat.set_shader_parameter("net_tex", ims[1])
	net_mat.set_shader_parameter("barb_tex", ims[2])
	_ok = true
	print("HD wire fences: pixel stock fence at %d texels/m (posts, netting, barbed wire, foot plants)%s" % [int(PPM),
		", torn about 1 piece in %d" % int(BREAK_EVERY) if breaks_on else ""])

## Scatter._add_type: a cell's wire_fence pieces (tile-local, MultiMesh row layout + colour).
static func add(sc: Node, node: Node3D, cell: Dictionary, buf: PackedFloat32Array, n: int) -> void:
	var p: Node = sc.get_node_or_null("HdWire")
	if p == null:
		p = load("res://scripts/hd_wire.gd").new()
		p.name = "HdWire"
		sc.add_child(p)
	var w: WorldData = sc.world
	w.on_road(0.0, 0.0)
	var ts := w.tile_size
	var ij := Vector2i(roundi(node.position.x / ts), roundi(node.position.z / ts))
	var job := Job.new()
	job.buf = buf
	job.n = n
	job.origin = node.position
	job.heights = w.load_tile_heights(ij)
	job.hn = w.hi_n
	job.hres = w.hi_res
	job.world = w
	job.breaks_on = breaks_on
	job.foot_cells = HdWalls.foot_cells if HdWalls.active() else {}
	if job.heights.size() != job.hn * job.hn:
		job.heights = PackedFloat32Array()
	job.task = WorkerThreadPool.add_task(job.run, false, "hd wire %s" % ij)
	p.jobs.append([job, node, cell, sc])

func _process(_dt: float) -> void:
	if jobs.is_empty():
		return
	var keep: Array = []
	for jn in jobs:
		var job: Job = jn[0]
		if not WorkerThreadPool.is_task_completed(job.task):
			keep.append(jn)
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		var node = jn[1]
		if not is_instance_valid(node) or not (node as Node3D).is_inside_tree():
			continue
		_finish(job, node, jn[2])
	jobs = keep

func _exit_tree() -> void:
	for jn in jobs:
		WorkerThreadPool.wait_for_task_completion((jn[0] as Job).task)
	jobs.clear()

func _finish(job: Job, node: Node3D, cell: Dictionary) -> void:
	if job.wires != null:
		job.wires.surface_set_material(0, net_mat)
		var mi := MeshInstance3D.new()
		mi.mesh = job.wires
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = FENCE_RANGE
		mi.visible = false
		node.add_child(mi)
		(cell["props"] as Array).append(mi)
	if not job.posts.is_empty():
		var pm := _mmi(node, post_mesh, job.posts, job.posts.size() / 16, false)
		pm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		pm.visibility_range_end = FENCE_RANGE
		(cell["props"] as Array).append(pm)
	if not job.foot.is_empty() and HdWalls.foot_mesh != null:
		var fm := _mmi(node, HdWalls.foot_mesh, job.foot, job.foot.size() / 20, true)
		fm.visibility_range_end = FOOT_NEAR + 60.0
		(cell["props"] as Array).append(fm)
	cell["show"] = null
	counts["jobs"] += 1
	counts["pieces"] += job.n
	counts["posts"] += job.posts.size() / 16
	counts["breaks"] += job.breaks
	for ln in job.log_lines:
		print(ln)
	if int(counts["jobs"]) % 5 == 0:
		print("HD wire totals: %d fence pieces, %d posts, %d torn" % [counts["pieces"], counts["posts"], counts["breaks"]])

static func _mmi(node: Node3D, mesh: Mesh, buf: PackedFloat32Array, n: int, custom: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = custom
	mm.mesh = mesh
	mm.instance_count = n
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visible = false
	node.add_child(mmi)
	return mmi

class Job:
	extends RefCounted
	var buf := PackedFloat32Array()
	var n := 0
	var origin := Vector3.ZERO
	var heights := PackedFloat32Array()
	var hn := 257
	var hres := 2.0
	var world: WorldData
	var breaks_on := true
	var foot_cells := {}
	var task := -1
	var wires: ArrayMesh = null
	var posts := PackedFloat32Array()
	var foot := PackedFloat32Array()
	var breaks := 0
	var log_lines: Array = []
	var v := PackedVector3Array()
	var nr := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()

	static func _h2(x: int, z: int, s: int) -> float:
		var h := (x * 73856093) ^ (z * 19349663) ^ (s * 83492791)
		h = (h ^ (h >> 13)) * 1274126177
		h = h ^ (h >> 16)
		return float(h & 0xFFFF) / 65535.0

	func ground(x: float, z: float) -> float:
		if heights.is_empty():
			return 0.0
		var fx := clampf(x / hres, 0.0, hn - 1.001)
		var fz := clampf(z / hres, 0.0, hn - 1.001)
		var x0 := int(fx)
		var z0 := int(fz)
		var tx := fx - x0
		var tz := fz - z0
		var a := lerpf(heights[z0 * hn + x0], heights[z0 * hn + x0 + 1], tx)
		var b := lerpf(heights[(z0 + 1) * hn + x0], heights[(z0 + 1) * hn + x0 + 1], tx)
		return lerpf(a, b, tz)

	## a strip from p to q (tile-local x / z), foot `y0` over the ground, `h` tall, following the ground every SUB m;
	## UV u from u0 (metres), v 0..h; UV2.x = kind
	func _strip(p: Vector2, q: Vector2, y0: float, h: float, u0: float, kind: float) -> void:
		var L := p.distance_to(q)
		var k := maxi(1, ceili(L / SUB))
		var d := (q - p) / maxf(L, 1e-4)
		var nrm := Vector3(-d.y, 0.0, d.x)
		var base := v.size()
		for j in k + 1:
			var t := float(j) / k
			var x := lerpf(p.x, q.x, t)
			var z := lerpf(p.y, q.y, t)
			var g := ground(x, z) + y0
			v.append(Vector3(x, g, z))
			v.append(Vector3(x, g + h, z))
			for e in 2:
				nr.append(nrm)
				uv2.append(Vector2(kind, 0.0))
			uv.append(Vector2(u0 + L * t, 0.0))
			uv.append(Vector2(u0 + L * t, h))
		for j in k:
			var a := base + j * 2
			idx.append_array(PackedInt32Array([a, a + 2, a + 1, a + 1, a + 2, a + 3]))

	## a flat sprite quad: foot point p (tile-local x, y, z), along dir2 (unit, x / z) w wide, h tall; UV 0..w, 0..h
	func _quad(p: Vector3, dir2: Vector2, w: float, h: float, kind: float) -> void:
		var base := v.size()
		var a := Vector3(dir2.x, 0.0, dir2.y) * w
		var nrm := Vector3(-dir2.y, 0.0, dir2.x)
		for c in [[Vector3.ZERO, Vector2(0, 0)], [a, Vector2(w, 0)], [Vector3(0, h, 0), Vector2(0, h)], [a + Vector3(0, h, 0), Vector2(w, h)]]:
			v.append(p + (c[0] as Vector3))
			nr.append(nrm)
			uv.append(c[1])
			uv2.append(Vector2(kind, 0.0))
		idx.append_array(PackedInt32Array([base, base + 1, base + 2, base + 2, base + 1, base + 3]))

	func run() -> void:
		var A := PackedVector2Array()
		var B := PackedVector2Array()
		var ends := {}
		for i in n:
			var o := i * 16
			var X := Vector2(buf[o], buf[o + 8])
			var O := Vector2(buf[o + 3], buf[o + 11])
			A.append(O - X * 0.5)
			B.append(O + X * 0.5)
			for e in 2:
				var p := A[i] if e == 0 else B[i]
				var k := Vector2i(roundi(p.x * 10.0), roundi(p.y * 10.0))
				ends[k] = int(ends.get(k, 0)) + 1
		# torn pieces: per BREAK_CELL square, the lowest-hash piece in its middle 20 x 20 m whose two ends both join
		# another piece, with a chance of (fence length there in 3 m pieces) / BREAK_EVERY
		var brk := {}
		if breaks_on:
			var cells := {}
			for i in n:
				var m := origin + Vector3((A[i].x + B[i].x) * 0.5, 0.0, (A[i].y + B[i].y) * 0.5)
				var ck := Vector2i(floori(m.x / BREAK_CELL), floori(m.z / BREAK_CELL))
				if not cells.has(ck):
					cells[ck] = [0.0, -1, 2.0]
				var c: Array = cells[ck]
				var L := A[i].distance_to(B[i])
				c[0] = float(c[0]) + L / 3.0
				if L < 2.0:
					continue
				var ka := Vector2i(roundi(A[i].x * 10.0), roundi(A[i].y * 10.0))
				var kb := Vector2i(roundi(B[i].x * 10.0), roundi(B[i].y * 10.0))
				if int(ends.get(ka, 0)) < 2 or int(ends.get(kb, 0)) < 2:
					continue
				var fx := fposmod(m.x, BREAK_CELL)
				var fz := fposmod(m.z, BREAK_CELL)
				if fx < 6.0 or fx > BREAK_CELL - 6.0 or fz < 6.0 or fz > BREAK_CELL - 6.0:
					continue
				var h := _h2(roundi(m.x * 4.0), roundi(m.z * 4.0), 951)
				if h < float(c[2]):
					c[1] = i
					c[2] = h
			for ck in cells:
				var c: Array = cells[ck]
				if int(c[1]) >= 0 and _h2(ck.x, ck.y, 952) < minf(2.0 * float(c[0]) / BREAK_EVERY, 0.95):
					brk[int(c[1])] = true
		# posts, one per joint
		var done := {}
		for i in n:
			var d := (B[i] - A[i]).normalized()
			for e in 2:
				var p := A[i] if e == 0 else B[i]
				var k := Vector2i(roundi(p.x * 10.0), roundi(p.y * 10.0))
				if done.has(k):
					continue
				done[k] = true
				var X := Vector3(d.x, 0.0, d.y) * POST_W
				var Z := Vector3(-d.y, 0.0, d.x) * POST_W
				var g := ground(p.x, p.y)
				posts.append_array(PackedFloat32Array([X.x, 0.0, Z.x, p.x, 0.0, POST_UP + POST_SINK, 0.0, g - POST_SINK,
					X.z, 0.0, Z.z, p.y, 1.0, 1.0, 1.0, 1.0]))
		# netting, barbed wire, foot plants
		var rng := RandomNumberGenerator.new()
		for i in n:
			var a := A[i]
			var b := B[i]
			var L := a.distance_to(b)
			if L < 0.05:
				continue
			var d := (b - a) / L
			var wa := origin + Vector3(a.x, 0.0, a.y)
			rng.seed = hash(Vector3i(roundi(wa.x * 10.0), roundi(wa.z * 10.0), 61))
			if brk.has(i):
				breaks += 1
				_strip(a, b, 0.0, NET_H, 1.0 - L * 0.5, 1.0)
				var gap := 0.25
				var mid := (a + b) * 0.5
				var ca := mid - d * gap
				var cb := mid + d * gap
				_strip(a, ca, BARB_Y, 5.0 / PPM, 0.0, 2.0)
				_strip(cb, b, BARB_Y, 5.0 / PPM, 0.0, 2.0)
				# curled ends: the sprite's strand (row 6 of 8 from the top, 1.5 texels up) meets the wire
				var yb := BARB_Y + 2.5 / PPM - 1.5 / PPM
				_quad(Vector3(ca.x, ground(ca.x, ca.y) + yb, ca.y), d, 0.25, 0.25, 3.0)
				_quad(Vector3(cb.x, ground(cb.x, cb.y) + yb, cb.y), -d, 0.25, 0.25, 3.0)
				if log_lines.size() < 40:
					log_lines.append("HD wire: torn fence at (%.1f, %.1f)" % [origin.x + mid.x, origin.z + mid.y])
			else:
				var u0 := floorf(rng.randf() * 64.0) / PPM
				_strip(a, b, 0.0, NET_H, u0, 0.0)
				_strip(a, b, BARB_Y, 5.0 / PPM, u0, 2.0)
			if not foot_cells.is_empty():
				_foot(a, d, L, rng)
		if not v.is_empty():
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = v
			arr[Mesh.ARRAY_NORMAL] = nr
			arr[Mesh.ARRAY_TEX_UV] = uv
			arr[Mesh.ARRAY_TEX_UV2] = uv2
			arr[Mesh.ARRAY_INDEX] = idx
			wires = ArrayMesh.new()
			wires.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	const KINDS := [["grass_long_0", 0.2], ["grass_long_1", 0.2], ["grass_long_2", 0.14], ["grass_mid_0", 0.12],
		["grass_mid_1", 0.1], ["campion", 0.05], ["stitchwort", 0.05], ["buttercup", 0.05], ["nettle", 0.04], ["dock", 0.05]]
	const BLOOM := {"campion": [0.6, 2.2], "stitchwort": [0.3, 1.4], "buttercup": [0.65, 1.95]}

	## long grass and flowers on both sides of a piece (and through the netting), as hd_walls.gd's wall foot
	func _foot(a: Vector2, d: Vector2, L: float, rng: RandomNumberGenerator) -> void:
		var s2 := Vector2(-d.y, d.x)
		var u := rng.randf_range(0.0, 0.15)
		while u < L:
			var off := (rng.randf() * 2.0 - 1.0) * 0.35
			var p := a + d * u + s2 * off
			u += rng.randf_range(0.07, 0.15)
			var wx := origin.x + p.x
			var wz := origin.z + p.y
			if rng.randf() > 0.5:
				continue
			if world.on_road(wx, wz, 0.25) or world.in_box(wx, wz, 0.5) or world.on_turnaround(wx, wz):
				continue
			var r := rng.randf()
			var name: String = "grass_mid_0"
			for kd in KINDS:
				r -= float(kd[1])
				if r <= 0.0:
					name = kd[0]
					break
			if not foot_cells.has(name):
				continue
			var cell: Array = foot_cells[name]
			var sc := rng.randf_range(0.7, 0.95)     # (the GIF's foot grass reaches a third of the netting)
			var sx := float(cell[2]) / PPM * sc
			var sy := float(cell[3]) / PPM * sc
			var y := ground(p.x, p.y) - 0.03
			var bl: Array = BLOOM.get(name, [0.0, 0.0])
			var mir := -1.0 if rng.randf() < 0.5 else 1.0
			foot.append_array(PackedFloat32Array([sx, 0.0, 0.0, p.x, 0.0, sy, 0.0, y, 0.0, 0.0, 1.0, p.y,
				rng.randf_range(0.86, 1.04), float(bl[0]) / 4.0, float(bl[1]) / 4.0, 1.0 if BLOOM.has(name) else 0.0,
				float(cell[0]), float(cell[1]), float(cell[2]) * mir, float(cell[3])]))
