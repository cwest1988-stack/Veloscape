extends Node3D
## Railway bridges over the road (owner, 20 Nov 2026: "can you add bridges over the road, a typical
## british train bridge"). The builder (rail.py) finds where a mapped railway crosses over the route:
## world.json `rail_bridges` [{s, x, z, y, dx, dz, tracks, name, deck, disused}]. Each is drawn here as
## the classic British "low bridge": blue-brick abutments either side of the road (their tops stepping
## down with the embankment), a painted steel plate-girder deck across the road with stiffener ribs and
## cross girders underneath, ballast and rails on top, the line carried away on grassy embankments
## dotted with scrub until it meets the ground. The deck colour is one of a few railway liveries
## (a hash of where it is). Built once at load (main._load_world); props shader, so it takes part in the
## holo reveal like any wall. Use with preload (no class_name).

const CLEARANCE := 5.1          # road to the underside of the deck
const DECK_D := 0.75            # deck slab: underside to the top of the ballast bed
const GIRDER_H := 1.75          # plate girders, from the underside up (stand ~1 m above the rails)
const TRACK_GAP := 3.6          # m between track centres
const GAUGE := 1.435
const ABUT_DEPTH := 1.8         # abutment thickness behind its face
const EMB_LEN := 160.0          # m of embankment either side, at most
const EMB_SLOPE := 1.6          # horizontal per vertical on the embankment sides
const LIVERIES := [Color(0.12, 0.22, 0.16), Color(0.17, 0.21, 0.29), Color(0.34, 0.10, 0.08), Color(0.11, 0.11, 0.12)]

var world: WorldData
var _mats := {}
var _lib: MeshLib
var _tex: SharedTextures
var _tree_mesh: Mesh = null

func build(w: WorldData, lib: MeshLib, tex: SharedTextures = null) -> void:
	world = w
	_lib = lib
	_tex = tex
	for c in get_children():
		c.queue_free()
	var list: Array = world.rail_bridges
	if list.is_empty():
		return
	var brick: ShaderMaterial = (lib.materials["garden_wall"] as ShaderMaterial).duplicate()
	brick.set_shader_parameter("coping", false)
	brick.set_shader_parameter("base_color", Color(0.40, 0.34, 0.36))      # dark engineering brick
	_mats["brick"] = brick
	var bimg := Image.load_from_file(Settings.assets_dir().path_join("textures/house_kit/wall_1.png")) 		if FileAccess.file_exists(Settings.assets_dir().path_join("textures/house_kit/wall_1.png")) else null
	if bimg != null and tex != null:
		bimg.generate_mipmaps()
		var bm := ShaderMaterial.new()
		bm.shader = preload("res://shaders/rail_brick.gdshader")
		bm.set_shader_parameter("brick_tex", ImageTexture.create_from_image(bimg))
		bm.set_shader_parameter("noise_tex", tex.noise)
		_mats["brick"] = bm
	var plain: ShaderMaterial = lib.materials["plain"]
	_mats["grass"] = _tinted(plain, Color(0.30, 0.37, 0.16))
	if tex != null and tex.has_albedo:
		var em := ShaderMaterial.new()
		em.shader = preload("res://shaders/rail_embankment.gdshader")
		em.set_shader_parameter("grass_tex", tex.albedo_array)
		em.set_shader_parameter("noise_tex", tex.noise)
		var gt: Color = SharedTextures.LAYER_TEXTURE_TINT[0]
		em.set_shader_parameter("grass_tint", Vector3(gt.r, gt.g, gt.b))
		_mats["grass"] = em
	_mats["ballast"] = _tinted(plain, Color(0.36, 0.33, 0.29))
	if _mats["grass"] is ShaderMaterial and (_mats["grass"] as ShaderMaterial).shader.resource_path.ends_with("rail_embankment.gdshader"):
		var bal: ShaderMaterial = (_mats["grass"] as ShaderMaterial).duplicate()
		bal.set_shader_parameter("layer", 6.0)          # the terrain's gravel
		bal.set_shader_parameter("side_layer", 6.0)
		bal.set_shader_parameter("dry", 0.0)
		bal.set_shader_parameter("grass_tint", Vector3(0.62, 0.6, 0.58))
		_mats["ballast"] = bal
	_mats["sleeper"] = _tinted(plain, Color(0.50, 0.49, 0.46))
	_mats["fence"] = _tinted(plain, Color(0.55, 0.54, 0.50))
	_mats["wire"] = _tinted(plain, Color(0.25, 0.25, 0.25))
	_mats["stripes"] = _stripe_material(lib, tex)
	if lib.tree_variants.has("tree_broad_1") and not (lib.tree_variants["tree_broad_1"] as Array).is_empty():
		_tree_mesh = lib.tree_variants["tree_broad_1"][0]["near"]
	elif lib.near.has("tree_broad_1"):
		_tree_mesh = lib.near["tree_broad_1"]
	_mats["steel"] = _tinted(plain, Color(0.30, 0.28, 0.26))
	_mats["under"] = _tinted(plain, Color(0.10, 0.10, 0.10))
	var bush_mesh: Mesh = lib.near.get("bush") if lib.near.has("bush") else null
	var where: Array = []
	for b in list:
		if world.owns_s(float(b.get("s", 0.0))):      # (a journey section: only its own stretch's bridges)
			_bridge(b, bush_mesh)
		where.append("%.2f" % (float(b["s"]) / 1000.0))
	print("Railway bridges: %d at km %s" % [list.size(), ", ".join(where)])

func _tinted(base: ShaderMaterial, c: Color) -> ShaderMaterial:
	var m: ShaderMaterial = base.duplicate()
	m.set_shader_parameter("base_color", c)
	return m

func _bridge(b: Dictionary, bush_mesh: Mesh) -> void:
	var s := float(b["s"])
	var po := world.pose_at(s)
	var c: Vector3 = po["pos"]
	var F: Vector3 = po["flat_forward"]
	var R := F.cross(Vector3.UP).normalized()            # road's right
	var hw: float = po["half_width"]
	var D := Vector3(float(b["dx"]), 0, float(b["dz"])).normalized()
	var N := Vector3(-D.z, 0, D.x)                       # across the railway
	var tracks := int(b.get("tracks", 2))
	var W := tracks * TRACK_GAP + 2.4                    # deck width across the line
	var deck_y := c.y + float(b.get("headroom", CLEARANCE))
	var top_y := deck_y + DECK_D                         # top of the ballast bed / embankment top
	var dr := absf(D.dot(R))
	dr = maxf(dr, 0.35)                                  # very skew crossings: treated as 70 deg
	var L := hw + (3.2 if world.pavement_at(s, -1.0) or world.pavement_at(s, 1.0) else 2.4)   # face of each abutment, from the road's middle
	var seed := absi(int(c.x * 7.3) ^ int(c.z * 3.1))
	var livery: Color = LIVERIES[seed % LIVERIES.size()]
	var paint: Material = _tinted(_mats["steel"], livery)
	if _tex != null:
		var sm := ShaderMaterial.new()
		sm.shader = preload("res://shaders/rail_steel.gdshader")
		sm.set_shader_parameter("paint", livery)
		sm.set_shader_parameter("noise_tex", _tex.noise)
		sm.set_shader_parameter("deck_y", deck_y)
		sm.set_shader_parameter("girder_h", GIRDER_H)
		sm.set_shader_parameter("age", 0.9 if b.get("disused", false) else 0.45)
		paint = sm
	var brick_m: Material = _mats["brick"]
	if brick_m is ShaderMaterial and (brick_m as ShaderMaterial).shader.resource_path.ends_with("rail_brick.gdshader"):
		brick_m = (brick_m as ShaderMaterial).duplicate()
		(brick_m as ShaderMaterial).set_shader_parameter("deck_y", deck_y)
		(brick_m as ShaderMaterial).set_shader_parameter("blue", 1.0 if seed % 5 < 3 else 0.0)   # blue engineering brick on 3 in 5

	# ---- abutments: a wall either side of the road, face parallel to the road, its top following the
	# embankment's cross-section (flat under the deck, stepping down the side slopes to the ground)
	var st_b := _st()
	for side: float in [-1.0, 1.0]:
		_abutment(st_b, c, F, R, N, D, side, L, W, deck_y, top_y)

	# ---- the deck: span along the railway from abutment to abutment (+ bearings)
	var a_end := (L + 1.0) / dr
	var st_p := _st()
	var st_u := _st()
	var st_bal := _st()
	var st_r := _st()
	_st_sleep = _st()
	for e: float in [-1.0, 1.0]:
		var n0: float = e * (W * 0.5 - 0.2)
		var gc := c + N * n0 + Vector3(0, deck_y + GIRDER_H * 0.5 - c.y, 0)
		_obox(st_p, gc, D * a_end, Vector3.UP * GIRDER_H * 0.5, N * 0.16)          # web
		_obox(st_p, gc + Vector3.UP * (GIRDER_H * 0.5 + 0.03), D * a_end, Vector3.UP * 0.035, N * 0.3)   # top flange
		_obox(st_p, gc - Vector3.UP * (GIRDER_H * 0.5 - 0.03), D * a_end, Vector3.UP * 0.035, N * 0.3)   # bottom flange
		var k := -a_end + 0.6
		while k < a_end - 0.4:                                                    # stiffeners, both faces
			for f: float in [-1.0, 1.0]:
				_obox(st_p, gc + D * k + N * f * 0.2, D * 0.05, Vector3.UP * GIRDER_H * 0.46, N * 0.06)
			k += 1.3
	# the deck slab, its underside dark, cross girders under it
	_obox(st_u, c + Vector3(0, deck_y + DECK_D * 0.5 - c.y, 0), D * a_end, Vector3.UP * DECK_D * 0.5, N * (W * 0.5 - 0.3))
	var q := -a_end + 0.5
	while q < a_end:
		_obox(st_p, c + D * q + Vector3(0, deck_y - 0.12 - c.y, 0), D * 0.12, Vector3.UP * 0.12, N * (W * 0.5 - 0.35))
		q += 1.6
	# a white edge on the girder bottoms facing the road? no: a height sign on each face (below)

	# ---- embankments either side, ballast and rails along the whole length
	var a_start := (L + ABUT_DEPTH) / dr - 0.6
	for e: float in [-1.0, 1.0]:
		var prev: Array = []
		var a := a_start
		var bush_xf: Array = []
		var tree_xf: Array = []
		_edges = []
		var rng := RandomNumberGenerator.new()
		rng.seed = seed + int(e * 7.0)
		while a < EMB_LEN:
			if _in_span(b, e * a):
				prev = []
				a += 3.0
				continue
			var cen := c + D * (e * a)
			var g := world.height_at(cen.x, cen.z)
			var hgt := top_y - g
			if hgt < 0.25:
				break
			var bw := W * 0.5 + EMB_SLOPE * hgt
			var gl := world.height_at(cen.x - N.x * bw, cen.z - N.z * bw)
			var gr := world.height_at(cen.x + N.x * bw, cen.z + N.z * bw)
			var row := _clip_row(cen, N, [-(bw + 0.6), -W * 0.5, W * 0.5, bw + 0.6], [gl - 0.4, top_y - 0.05, top_y - 0.05, gr - 0.4],
				c, R, L + ABUT_DEPTH - 0.3)
			if row.is_empty():
				prev = []
				a += 3.0
				continue
			if not prev.is_empty():
				for k in 3:
					var nrm: Vector3 = ((row[k + 1] - row[k]).cross(prev[k] - row[k])).normalized() * e
					if nrm.y < 0.0:
						nrm = -nrm
					MeshLib._quad(_st_emb(e), prev[k], row[k], row[k + 1], prev[k + 1], nrm)
				# scrub on the slopes
				if bush_mesh != null and rng.randf() < 0.55:
					var sd := -1.0 if rng.randf() < 0.5 else 1.0
					var off := rng.randf_range(W * 0.5 + 0.8, bw - 0.6)
					var bp := cen + N * sd * off
					var by := lerpf(top_y, world.height_at(bp.x, bp.z), (off - W * 0.5) / maxf(bw - W * 0.5, 0.1))
					var sc := rng.randf_range(1.2, 2.6)
					bush_xf.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * 0.8, sc)), Vector3(bp.x, by - 0.2, bp.z)))
			prev = row
			_edges.append([row[1], row[2]])
			# trees self-seeded on the lower half of the banks (birch, sycamore), clear of the road
			if _tree_mesh != null and rng.randf() < 0.12 and a > a_start + 12.0:
				var sd2 := -1.0 if rng.randf() < 0.5 else 1.0
				var off2 := rng.randf_range(lerpf(W * 0.5, bw, 0.5), bw - 0.5)
				var tp := cen + N * sd2 * off2
				var th := rng.randf_range(6.0, 11.0)
				var ty := lerpf(top_y, world.height_at(tp.x, tp.z), (off2 - W * 0.5) / maxf(bw - W * 0.5, 0.1))
				tree_xf.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * th), Vector3(tp.x, ty - 0.3, tp.z)))
			a += 3.0
		# ballast and rails along the embankment, from the deck end
		_track(st_bal, st_r, c, D, N, e * (-0.2), e * a, top_y, tracks)
		# the girders' steel side walls carry on along the whole embankment (owner, 20 Nov 2026: "extend
		# the metal wall of the bridge so its carries on for the whole embankment"), except where a water
		# span has its own girders; they replace the lineside fence
		var lo := a_end
		var cuts: Array = []
		for sp in b.get("spans", []):
			var s0 := float(sp[0]) * e
			var s1 := float(sp[1]) * e
			var lo_c := minf(s0, s1)
			if lo_c > 0.0 and lo_c < (L + ABUT_DEPTH) / dr + 10.0:
				lo_c = a_end                    # as below: a span next to the road bridge carries straight on from its deck
			cuts.append([lo_c, maxf(s0, s1)])
		cuts.sort_custom(func(x, y): return x[0] < y[0])
		for cut in cuts:
			var c0: float = maxf(float(cut[0]), a_end)
			if c0 > lo + 0.5 and c0 < a:
				_side_walls(st_p, c, D, N, W, deck_y, e * lo, e * c0)
			lo = maxf(lo, float(cut[1]))
		if a > lo + 0.5:
			_side_walls(st_p, c, D, N, W, deck_y, e * lo, e * a)
		if not tree_xf.is_empty():
			_multimesh(_tree_mesh, tree_xf, Color(1, 1, 1), true)
		if not bush_xf.is_empty():
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = bush_mesh
			mm.instance_count = bush_xf.size()
			for i in bush_xf.size():
				mm.set_instance_transform(i, bush_xf[i])
				mm.set_instance_color(i, Color(0.85, 0.95, 0.75))
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			add_child(mmi)
	for sp in b.get("spans", []):
		var a0 := float(sp[0])
		var a1 := float(sp[1])
		var near := (L + ABUT_DEPTH) / dr + 10.0          # water right beside the bridge: one deck from the road on
		if a0 > 0.0 and a0 < near:
			a0 = a_end - 0.5
		elif a1 < 0.0 and a1 > -near:
			a1 = -a_end + 0.5
		_span(st_p, st_u, st_b, c, D, N, a0, a1, W, deck_y, top_y, R, L + ABUT_DEPTH - 0.3, a_end)
	_commit(st_b, brick_m, true)
	_commit(st_p, paint, true)
	_dressing(b, c, F, R, N, D, W, L, dr, deck_y, livery)
	_commit(st_u, _mats["under"], false)
	for e: float in [-1.0, 1.0]:
		if _emb.has(e):
			_commit(_emb[e], _mats["grass"], false)
	_emb.clear()
	_commit(st_bal, _mats["ballast"], false)
	_commit(st_r, _mats["steel"], false)
	_commit(_st_sleep, _mats["sleeper"], false)

## The plate-girder side walls (web, flanges, stiffeners on both faces) along the line from a0 to a1
## (signed metres from the crossing), both sides, at the deck girders' height.
func _side_walls(st_p: SurfaceTool, c: Vector3, D: Vector3, N: Vector3, W: float, deck_y: float, a0: float, a1: float) -> void:
	var mid := (a0 + a1) * 0.5
	var half := absf(a1 - a0) * 0.5
	for e: float in [-1.0, 1.0]:
		var gc := c + D * mid + N * e * (W * 0.5 - 0.2) + Vector3(0, deck_y + GIRDER_H * 0.5 - c.y, 0)
		_obox(st_p, gc, D * half, Vector3.UP * GIRDER_H * 0.5, N * 0.16)
		_obox(st_p, gc + Vector3.UP * (GIRDER_H * 0.5 + 0.03), D * half, Vector3.UP * 0.035, N * 0.3)
		var k := -half + 0.6
		while k < half - 0.4:
			for f: float in [-1.0, 1.0]:
				_obox(st_p, gc + D * k + N * f * 0.2, D * 0.05, Vector3.UP * GIRDER_H * 0.46, N * 0.06)
			k += 1.3

## Is a (signed metres along the railway from the crossing) over water the builder found (spans)?
func _in_span(b: Dictionary, a: float) -> bool:
	for sp in b.get("spans", []):
		if a > float(sp[0]) and a < float(sp[1]):
			return true
	return false

## A girder span over water from a0 to a1 along the line: the same deck as over the road, and a brick
## end wall at each end that the embankment stops against (its top stepping down the slopes).
func _span(st_p: SurfaceTool, st_u: SurfaceTool, st_b: SurfaceTool, c: Vector3, D: Vector3, N: Vector3, a0: float, a1: float, W: float, deck_y: float, top_y: float, R: Vector3, lim: float, a_end: float) -> void:
	var mid := (a0 + a1) * 0.5
	var half := (a1 - a0) * 0.5 + 0.8
	var m := c + D * mid
	for e: float in [-1.0, 1.0]:
		var gc := m + N * e * (W * 0.5 - 0.2) + Vector3(0, deck_y + GIRDER_H * 0.5 - c.y, 0)
		_obox(st_p, gc, D * half, Vector3.UP * GIRDER_H * 0.5, N * 0.16)
		_obox(st_p, gc + Vector3.UP * (GIRDER_H * 0.5 + 0.03), D * half, Vector3.UP * 0.035, N * 0.3)
		var k := -half + 0.6
		while k < half - 0.4:
			for f: float in [-1.0, 1.0]:
				_obox(st_p, gc + D * k + N * f * 0.2, D * 0.05, Vector3.UP * GIRDER_H * 0.46, N * 0.06)
			k += 1.3
	_obox(st_u, m + Vector3(0, deck_y + DECK_D * 0.5 - c.y, 0), D * half, Vector3.UP * DECK_D * 0.5, N * (W * 0.5 - 0.3))
	for end: float in [a0, a1]:
		if absf(end) <= a_end:
			continue                                       # this end is the road bridge's own deck
		var p := c + D * end
		var nr2 := _n_range(p, N, c, R, lim)
		var g := world.height_at(p.x, p.z)
		var hgt := top_y - g
		var nb := W * 0.5 + EMB_SLOPE * maxf(hgt, 0.0) + 0.6
		var out := D * (1.0 if end > mid else -1.0)
		var front: Array = []
		var steps := 12
		var nlo := maxf(-nb, nr2.x)
		var nhi := minf(nb, nr2.y)
		if nhi - nlo < 0.5:
			continue
		for k2 in steps + 1:
			var n := nlo + (nhi - nlo) * k2 / steps
			var q := p + N * n
			var gq := world.height_at(q.x, q.z)
			var over := absf(n) - W * 0.5
			var yt := deck_y if over <= 0.0 else maxf(gq + 0.3, top_y - over / EMB_SLOPE - 0.15)
			front.append([Vector3(q.x, minf(gq, g) - 1.5, q.z), Vector3(q.x, minf(yt, deck_y), q.z)])
		for k2 in steps:
			var f0: Array = front[k2]
			var f1: Array = front[k2 + 1]
			var b0: Array = [f0[0] + out * ABUT_DEPTH, f0[1] + out * ABUT_DEPTH]
			var b1: Array = [f1[0] + out * ABUT_DEPTH, f1[1] + out * ABUT_DEPTH]
			MeshLib._quad(st_b, f0[0], f1[0], f1[1], f0[1], -out)
			MeshLib._quad(st_b, b0[0], b0[1], b1[1], b1[0], out)
			MeshLib._quad(st_b, f0[1], f1[1], b1[1], b0[1], Vector3.UP)

## The n (across the line) a point of the section through p may have and stay lim from the road's
## middle, measured across the road: Vector2(lo, hi).
func _n_range(p: Vector3, N: Vector3, c: Vector3, R: Vector3, lim: float) -> Vector2:
	var l0 := (p - c).dot(R)
	var nr := N.dot(R)
	var sgn := signf(l0)
	if sgn == 0.0:
		return Vector2(1, 0)
	if absf(nr) < 1e-4:
		return Vector2(-1e9, 1e9) if sgn * l0 >= lim else Vector2(1, 0)
	var b := (lim - sgn * l0) / (sgn * nr)
	return Vector2(b, 1e9) if sgn * nr > 0.0 else Vector2(-1e9, b)

## An embankment cross-section (profile points n across the line, heights y) cut where it would come
## within lim of the road's middle (measured across the road): on a skew crossing the sections, square
## to the railway, would otherwise reach across the road. The cut end lies behind the abutment.
func _clip_row(cen: Vector3, N: Vector3, ns: Array, ys: Array, c: Vector3, R: Vector3, lim: float) -> Array:
	var l0 := (cen - c).dot(R)                         # lateral of the row's centre
	var nr := N.dot(R)
	var sgn := signf(l0)
	if sgn == 0.0:
		return []
	# allowed n: sgn * (l0 + n * nr) >= lim
	var lo := -1e9
	var hi := 1e9
	if absf(nr) < 1e-4:
		if sgn * l0 < lim:
			return []
	elif sgn * nr > 0.0:
		lo = (lim * sgn - l0) / nr if nr != 0.0 else -1e9
		lo = (lim - sgn * l0) / (sgn * nr)
	else:
		hi = (lim - sgn * l0) / (sgn * nr)
	var n0 := maxf(float(ns[0]), lo)
	var n3 := minf(float(ns[3]), hi)
	if n3 - n0 < 0.5:
		return []
	var out: Array = []
	for k in 4:
		var n := clampf(float(ns[k]), n0, n3)
		# height along the profile at n
		var y: float = ys[0]
		for j in 3:
			var a: float = ns[j]
			var b: float = ns[j + 1]
			if n >= a and n <= b:
				y = lerpf(float(ys[j]), float(ys[j + 1]), (n - a) / maxf(b - a, 1e-4))
		out.append(Vector3(cen.x + N.x * n, y, cen.z + N.z * n))
	return out

var _emb := {}
var _edges: Array = []
var _st_sleep: SurfaceTool = null

## A black and yellow striped texture for the hazard boards on the girders.
func _stripe_material(lib: MeshLib, tex: SharedTextures) -> Material:
	var img := Image.create(128, 32, false, Image.FORMAT_RGB8)
	for y in 32:
		for x in 128:
			var k := int(floor((x + y) / 16.0)) % 2
			img.set_pixel(x, y, Color(0.95, 0.72, 0.02) if k == 0 else Color(0.03, 0.03, 0.03))
	img.generate_mipmaps()
	var m: ShaderMaterial = lib._props(9, Color(1, 1, 1), tex)
	m.set_shader_parameter("detail_tex", ImageTexture.create_from_image(img))
	return m

func _multimesh(mesh: Mesh, xfs: Array, col: Color, shadows: bool) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
		mm.set_instance_color(i, col)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

## Lineside fence along both top edges of an embankment: concrete posts every other section, three
## strands of wire between them.
func _fence(edges: Array) -> void:
	if edges.size() < 2:
		return
	var st := _st()
	var sw := _st()
	for side in 2:
		var last := Vector3.ZERO
		var have := false
		for k in range(0, edges.size(), 2):
			var e: Array = edges[k]
			var o: Vector3 = e[side]
			var inward: Vector3 = ((e[1 - side] as Vector3) - o).normalized()
			var p := o + inward * 0.25
			_obox(st, p + Vector3.UP * 0.6, Vector3(0.06, 0, 0), Vector3.UP * 0.7, Vector3(0, 0, 0.06))
			if have:
				for h: float in [0.45, 0.8, 1.15]:
					var a := last + Vector3.UP * h
					var b := p + Vector3.UP * h
					var mid := (a + b) * 0.5
					var dirv := b - a
					var side_v := dirv.cross(Vector3.UP).normalized() * 0.008
					_obox(sw, mid, dirv * 0.5, Vector3.UP * 0.008, side_v)
			last = p
			have = true
	_commit(st, _mats["fence"], true)
	_commit(sw, _mats["wire"], false)

## What makes it read as a real British railway bridge from the road: black and yellow hazard boards
## along the bottom of the girders over the road, the red-ring headroom sign on each face over the
## middle of the road, and the bridge's number plate on each abutment.
func _dressing(b: Dictionary, c: Vector3, F: Vector3, R: Vector3, N: Vector3, D: Vector3, W: float, L: float, dr: float, deck_y: float, livery: Color) -> void:
	var dR := D.dot(R)
	var nR := N.dot(R)
	var stp := _st()
	var sign_mat: Material = null
	var plate_mat: Material = null
	if b.has("sign") and _lib != null:
		sign_mat = _face_mat(str(b["sign"]))
		plate_mat = _face_mat(str(b.get("plate", "")))
	var st_sign := _st()
	var st_plate := _st()
	for e: float in [-1.0, 1.0]:
		var n0: float = e * (W * 0.5 - 0.2) + e * 0.165          # the girder web's outer face
		var nrm := N * e
		# where this face line is over the road's middle (lateral 0), and the road's width along it
		var a_mid := -n0 * nR / (dR if absf(dR) > 1e-3 else 1e-3)
		var half := (L - 0.3) / maxf(absf(dR), 0.35)
		var p0 := c + N * n0 + D * (a_mid - half)
		var p1 := c + N * n0 + D * (a_mid + half)
		var y0 := deck_y + 0.08
		var y1 := deck_y + 0.55
		var len_m := p0.distance_to(p1)
		_quad_uv(stp, Vector3(p0.x, y0, p0.z) + nrm * 0.01, Vector3(p1.x, y0, p1.z) + nrm * 0.01,
			Vector3(p1.x, y1, p1.z) + nrm * 0.01, Vector3(p0.x, y1, p0.z) + nrm * 0.01, nrm, Vector2(len_m / 0.47, 1.0))
		if sign_mat != null:
			var sc := c + N * n0 + D * a_mid + nrm * 0.03
			sc.y = deck_y + 1.05
			_disc(st_sign, sc, nrm, 0.42)
	_commit(stp, _mats["stripes"], false)
	if sign_mat != null:
		_commit(st_sign, sign_mat, false)
	# the number plate on each abutment's face, by the deck
	if plate_mat != null:
		var fn := F.dot(N)
		for side: float in [-1.0, 1.0]:
			var t := (W * 0.5 + 0.8 - side * L * nR) / (fn if absf(fn) > 0.2 else 0.2)
			var pc := c + R * side * (L - 0.03) + F * t
			pc.y = deck_y - 1.1
			var face := -R * side
			var rt := (-face).cross(Vector3.UP).normalized()
			_quad_uv(st_plate, pc - rt * 0.3 - Vector3.UP * 0.15, pc + rt * 0.3 - Vector3.UP * 0.15,
				pc + rt * 0.3 + Vector3.UP * 0.15, pc - rt * 0.3 + Vector3.UP * 0.15, face, Vector2(1, 1))
		_commit(st_plate, plate_mat, false)

func _face_mat(rel: String) -> Material:
	var path := world.dir.path_join(rel)
	if rel == "" or not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	img.generate_mipmaps()
	var m: ShaderMaterial = _lib._props(9, Color(1, 1, 1), _tex)
	m.set_shader_parameter("detail_tex", ImageTexture.create_from_image(img))
	return m

## A textured quad a, b, c, d (bottom-left, bottom-right, top-right, top-left seen from the front, n
## towards the viewer); uv_max = how many texture repeats across / up (images are top-down).
static func _quad_uv(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, uv_max: Vector2) -> void:
	var ua := Vector2(0, uv_max.y)
	var ub := Vector2(uv_max.x, uv_max.y)
	var uc := Vector2(uv_max.x, 0)
	var ud := Vector2(0, 0)
	MeshLib._tri(st, a, b, c, n, ua, ub, uc)
	MeshLib._tri(st, a, c, d, n, ua, uc, ud)

## A round sign face of radius r at centre, facing n, the image upright and unmirrored for a viewer.
static func _disc(st: SurfaceTool, centre: Vector3, n: Vector3, r: float) -> void:
	var rt := (-n).cross(Vector3.UP).normalized()
	var segs := 28
	for k in segs:
		var a0 := TAU * k / segs
		var a1 := TAU * (k + 1) / segs
		var p0 := centre + (rt * cos(a0) + Vector3.UP * sin(a0)) * r
		var p1 := centre + (rt * cos(a1) + Vector3.UP * sin(a1)) * r
		MeshLib._tri(st, centre, p0, p1, n, Vector2(0.5, 0.5), Vector2(0.5 + 0.5 * cos(a0), 0.5 - 0.5 * sin(a0)),
			Vector2(0.5 + 0.5 * cos(a1), 0.5 - 0.5 * sin(a1)))

func _st_emb(e: float) -> SurfaceTool:
	if not _emb.has(e):
		_emb[e] = _st()
	return _emb[e]

## Ballast beds and rails along the line from a0 to a1 (signed distances along D from the crossing).
func _track(st_bal: SurfaceTool, st_r: SurfaceTool, c: Vector3, D: Vector3, N: Vector3, a0: float, a1: float, top_y: float, tracks: int) -> void:
	var mid := (a0 + a1) * 0.5
	var half := absf(a1 - a0) * 0.5
	for t in tracks:
		var n := (float(t) - (tracks - 1) * 0.5) * TRACK_GAP
		var cen := c + D * mid + N * n
		_obox(st_bal, cen + Vector3(0, top_y + 0.12 - c.y, 0), D * half, Vector3.UP * 0.14, N * 1.5)
		var sl := -half + 0.35
		while sl < half:
			_obox(_st_sleep, cen + D * sl + Vector3(0, top_y + 0.28 - c.y, 0), D * 0.13, Vector3.UP * 0.06, N * 1.25)
			sl += 0.7
		for r: float in [-0.5, 0.5]:
			_obox(st_r, cen + N * (r * GAUGE) + Vector3(0, top_y + 0.33 - c.y, 0), D * half, Vector3.UP * 0.075, N * 0.035)

## One abutment: face along the road at lateral side * L, top flat at deck_y across the deck's width and
## stepping down the embankment's slopes, the wall going 1.2 m into the ground, ABUT_DEPTH thick.
func _abutment(st: SurfaceTool, c: Vector3, F: Vector3, R: Vector3, N: Vector3, D: Vector3, side: float, L: float, W: float, deck_y: float, top_y: float) -> void:
	var fn := F.dot(N)
	if absf(fn) < 0.2:
		fn = 0.2 * signf(fn + 1e-6)
	var rn := R.dot(N)
	var out := R * side                                   # away from the road
	# across the line from -nb to +nb: the deck plus the embankment slopes at this height
	var hgt := top_y - (c.y - 0.2)
	var nb := W * 0.5 + EMB_SLOPE * hgt + 0.6
	var steps := 14
	var front: Array = []
	var back: Array = []
	for k in steps + 1:
		var n := -nb + 2.0 * nb * k / steps
		var t := (n - side * L * rn) / fn                 # where along the road this n is on the face
		var p := c + out * L + F * t
		var g := world.height_at(p.x, p.z)
		var over := absf(n) - W * 0.5
		var ytop := deck_y if over <= 0.0 else maxf(g + 0.3, top_y - over / EMB_SLOPE - 0.15)
		ytop = minf(ytop, deck_y)
		front.append([Vector3(p.x, g - 1.2, p.z), Vector3(p.x, ytop, p.z)])
		var pb := p + out * ABUT_DEPTH
		back.append([Vector3(pb.x, g - 1.2, pb.z), Vector3(pb.x, ytop, pb.z)])
	for k in steps:
		var f0: Array = front[k]
		var f1: Array = front[k + 1]
		var b0: Array = back[k]
		var b1: Array = back[k + 1]
		MeshLib._quad(st, f0[0], f1[0], f1[1], f0[1], -out)                      # face to the road
		MeshLib._quad(st, b0[0], b0[1], b1[1], b1[0], out)                       # back
		var up: Vector3 = ((f1[1] - f0[1]).cross(b0[1] - f0[1])).normalized()
		if up.y < 0.0:
			up = -up
		MeshLib._quad(st, f0[1], f1[1], b1[1], b0[1], up)                        # top
	for k in [0, steps]:
		var f: Array = front[k]
		var bb: Array = back[k]
		var nrm := (F * (1.0 if k == steps else -1.0) * signf(fn))
		MeshLib._quad(st, f[0], f[1], bb[1], bb[0], nrm)

## An oriented box: centre and three half-extent vectors.
static func _obox(st: SurfaceTool, cen: Vector3, ax: Vector3, ay: Vector3, az: Vector3) -> void:
	var p := []
	for sz in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sx in [-1.0, 1.0]:
				p.append(cen + ax * sx + ay * sy + az * sz)
	var nx := ax.normalized()
	var ny := ay.normalized()
	var nz := az.normalized()
	MeshLib._quad(st, p[0], p[2], p[6], p[4], -nx)
	MeshLib._quad(st, p[1], p[5], p[7], p[3], nx)
	MeshLib._quad(st, p[0], p[4], p[5], p[1], -ny)
	MeshLib._quad(st, p[2], p[3], p[7], p[6], ny)
	MeshLib._quad(st, p[0], p[1], p[3], p[2], -nz)
	MeshLib._quad(st, p[4], p[6], p[7], p[5], nz)

static func _st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

func _commit(st: SurfaceTool, mat: Material, shadows: bool) -> void:
	var mesh := st.commit()
	if mesh == null or mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
