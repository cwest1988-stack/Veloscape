class_name MeshLib
extends RefCounted
## Procedurally generated scenery models (no external assets needed).
## Trees are normalised to height 1, other props to unit boxes; the builder scales them.

const FOLIAGE := preload("res://shaders/foliage.gdshader")
const PROPS := preload("res://shaders/props.gdshader")

var near := {}     # type -> Mesh (detailed)
var far := {}      # type -> Mesh (distance LOD), only for trees
var materials := {}
var variant_meshes := {}   # type -> Array[Mesh] (custom models with several variants)
var tree_variants := {}    # tree type -> Array[{near, far}] (several custom tree models per type)
var prop_top := {}         # custom street_light / telegraph_pole -> where its top leans out (x, z)
var street_lights: Array = []   # [{near, far, height, arm, style, name}] street-light models (models.gd)
var lod_variants := {}     # type -> Array[Mesh]: detailed custom meshes used close up, procedural far

var _tex_ref: SharedTextures   # kept for the small procedural props built below

func build(tex: SharedTextures) -> void:
	_tex_ref = tex
	var broad_leaf := SharedTextures.leaf_texture(256, 11, false)
	var conifer_leaf := SharedTextures.leaf_texture(256, 23, true)
	var hedge_leaf := SharedTextures.leaf_texture(256, 37, false)
	materials["foliage_broad"] = _foliage(broad_leaf, Color(0.30, 0.44, 0.15), 1.0)
	materials["foliage_conifer"] = _foliage(conifer_leaf, Color(0.16, 0.27, 0.12), 0.6)
	materials["foliage_bush"] = _foliage(broad_leaf, Color(0.30, 0.40, 0.14), 0.5)
	materials["foliage_hedge"] = _foliage(hedge_leaf, Color(0.24, 0.36, 0.12), 0.3)
	materials["bark"] = _props(1, Color(0.36, 0.29, 0.22), tex, tex.extra.get("bark"))
	materials["crown"] = _props(7, Color(0.20, 0.32, 0.10), tex)
	materials["crown_conifer"] = _props(7, Color(0.10, 0.18, 0.08), tex)
	materials["hedge_core"] = _props(7, Color(0.13, 0.22, 0.07), tex)
	materials["rock"] = _props(2, Color(0.62, 0.60, 0.56), tex, tex.extra.get("stone_wall"))
	materials["wall"] = _props(3, Color(1, 1, 1), tex, tex.extra.get("wall_stone"))
	if tex.extra.has("wall_stone_normal"):
		materials["wall"].set_shader_parameter("detail_normal_tex", tex.extra["wall_stone_normal"])
		materials["wall"].set_shader_parameter("use_detail_normal", true)
	# Front-garden walls in towns: brick (assets/textures/bricks_*) with a grey coping.
	materials["garden_wall"] = _props(3, Color(1, 1, 1), tex, tex.extra.get("bricks"))
	materials["garden_wall"].set_shader_parameter("wall_tex_size", 1.5)   # ~20 brick courses per repeat
	materials["garden_wall"].set_shader_parameter("coping", true)
	materials["garden_wall"].set_shader_parameter("damp", 0.15)
	if tex.extra.has("bricks_normal"):
		materials["garden_wall"].set_shader_parameter("detail_normal_tex", tex.extra["bricks_normal"])
		materials["garden_wall"].set_shader_parameter("use_detail_normal", true)
	# HD-2D (build spec A.7): the gate piers get their own capped mesh (_garden_pier) and material, so the
	# shader knows where its cap starts and draws it as a pier cap (models.gd _garden_px gives both the house
	# kit's brick tile).
	materials["garden_pier"] = (materials["garden_wall"] as ShaderMaterial).duplicate()
	materials["garden_pier"].set_shader_parameter("pier", true)
	materials["garden_pier"].set_shader_parameter("coping_y", PIER_CAP_Y)
	materials["garden_pier"].set_shader_parameter("cap_top", PIER_CAP_TOP)
	materials["garden_pier"].set_shader_parameter("cop_mid", Vector2(0.45, 0.45))
	materials["house"] = _props(4, Color(1, 1, 1), tex)
	materials["house_flat"] = _props(8, Color(1, 1, 1), tex)
	materials["roof"] = _props(5, Color(1, 1, 1), tex, tex.extra.get("roof_tiles"))
	materials["wood"] = _props(6, Color(1, 1, 1), tex)
	materials["wire"] = _props(0, Color(0.36, 0.35, 0.33), tex)
	materials["plain"] = _props(0, Color(1, 1, 1), tex)
	# Moorland shrubs (roadside UPLAND zone): woody core + painted sprig cards.
	materials["heather_core"] = _props(7, Color(0.34, 0.25, 0.24), tex)
	materials["lavender_core"] = _props(7, Color(0.30, 0.34, 0.24), tex)
	materials["gorse_core"] = _props(7, Color(0.09, 0.15, 0.05), tex)
	for k in ["heather", "lavender", "gorse"]:
		var fm := _foliage(_sprig_texture(k, 61 + k.length()), Color(1, 1, 1), 0.5 if k == "lavender" else 0.25)
		fm.set_shader_parameter("translucency", 0.12)
		materials["foliage_" + k] = fm

	for v in 3:
		near["tree_broad_%d" % v] = _broadleaf(100 + v, true)
		far["tree_broad_%d" % v] = _broadleaf(100 + v, false)
	for v in 2:
		near["tree_conifer_%d" % v] = _conifer(200 + v, true)
		far["tree_conifer_%d" % v] = _conifer(200 + v, false)
	near["bush"] = _bush(300)
	near["rock"] = _rock(400)
	# Roadside crags (builder TileScatter.rock_faces): bedded rock blocks, three shapes.
	materials["crag"] = _props(10, Color(1, 1, 1), tex, tex.extra.get("crag"))
	if tex.extra.has("crag_normal"):
		materials["crag"].set_shader_parameter("detail_normal_tex", tex.extra["crag_normal"])
		materials["crag"].set_shader_parameter("use_detail_normal", true)
	near["crag"] = _crag(700)
	variant_meshes["crag"] = [near["crag"], _crag(701), _crag(702)]
	near["wall"] = _wall()
	near["garden_wall"] = _garden_wall()
	near["garden_pier"] = _garden_pier()        # brick piers at front-garden openings
	near["hedge"] = _hedge(500)
	# Three hedge variants: Scatter deals hedge instances between them so runs don't repeat every 2 m.
	variant_meshes["hedge"] = [near["hedge"], _hedge(501), _hedge(502)]
	near["fence_rail"] = _fence_rail()
	near["wire_fence"] = _wire_fence()
	near["fence_post"] = _box_mesh(Vector3(-0.5, 0, -0.5), Vector3(0.5, 1, 0.5), materials["wood"])
	near["house_wall"] = _box_mesh(Vector3(-0.5, 0, -0.5), Vector3(0.5, 1, 0.5), materials["house"])
	near["house_wall_flat"] = _box_mesh(Vector3(-0.5, 0, -0.5), Vector3(0.5, 1, 0.5), materials["house_flat"])
	near["house_roof"] = _roof()
	near["house_roof_hip"] = _roof_hip()
	near["chimney"] = _box_mesh(Vector3(-0.5, 0, -0.5), Vector3(0.5, 1, 0.5), materials["plain"])
	near["gatepost"] = _box_mesh(Vector3(-0.5, 0, -0.5), Vector3(0.5, 1, 0.5), materials["wall"])
	# Field gates (builder plan.py): timber posts and a five-bar gate hung between them.
	near["gatepost_wood"] = _box_mesh(Vector3(-0.5, 0, -0.5), Vector3(0.5, 1, 0.5), materials["wood"])
	near["field_gate"] = _field_gate()
	# Roadside plan details (plan.py): stiles, livestock and small street furniture.
	near["stile"] = _stile()
	near["sheep"] = _animal(false)
	near["cow"] = _animal(true)
	near["post_box"] = _post_box(false)
	near["post_box_lamp"] = _post_box(true)
	near["grit_bin"] = _grit_bin()
	near["snow_pole"] = _snow_pole()
	near["heather"] = _shrub("heather", 600)
	near["lavender"] = _shrub("lavender", 610)
	near["gorse"] = _shrub("gorse", 620)

func _foliage(leaf: Texture2D, col: Color, wind: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = FOLIAGE
	m.set_shader_parameter("leaf_tex", leaf)
	m.set_shader_parameter("base_color", col)
	m.set_shader_parameter("wind_strength", wind)
	return m

func _props(kind: int, col: Color, tex: SharedTextures, detail: Texture2D = null) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = PROPS
	m.set_shader_parameter("kind", kind)
	m.set_shader_parameter("base_color", col)
	m.set_shader_parameter("noise_tex", tex.noise)
	if detail:
		m.set_shader_parameter("detail_tex", detail)
		m.set_shader_parameter("use_detail", true)
	return m

# ------------------------------------------------------------------ primitives
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3, ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO) -> void:
	# Godot front faces are clockwise: (b-a)x(c-a) must point away from n.
	if (b - a).cross(c - a).dot(n) > 0.0:
		var t := b; b = c; c = t
		var tu := ub; ub = uc; uc = tu
	st.set_normal(n); st.set_uv(ua); st.add_vertex(a)
	st.set_normal(n); st.set_uv(ub); st.add_vertex(b)
	st.set_normal(n); st.set_uv(uc); st.add_vertex(c)

static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
	_tri(st, a, b, c, n, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1))
	_tri(st, a, c, d, n, Vector2(0, 0), Vector2(1, 1), Vector2(0, 1))

static func _box(st: SurfaceTool, mn: Vector3, mx: Vector3) -> void:
	var p := [Vector3(mn.x, mn.y, mn.z), Vector3(mx.x, mn.y, mn.z), Vector3(mx.x, mx.y, mn.z), Vector3(mn.x, mx.y, mn.z),
		Vector3(mn.x, mn.y, mx.z), Vector3(mx.x, mn.y, mx.z), Vector3(mx.x, mx.y, mx.z), Vector3(mn.x, mx.y, mx.z)]
	_quad(st, p[0], p[1], p[2], p[3], Vector3.FORWARD)    # -Z
	_quad(st, p[5], p[4], p[7], p[6], Vector3.BACK)       # +Z
	_quad(st, p[4], p[0], p[3], p[7], Vector3.LEFT)
	_quad(st, p[1], p[5], p[6], p[2], Vector3.RIGHT)
	_quad(st, p[3], p[2], p[6], p[7], Vector3.UP)
	_quad(st, p[4], p[5], p[1], p[0], Vector3.DOWN)

static func _cylinder(st: SurfaceTool, a: Vector3, b: Vector3, r0: float, r1: float, segs: int, cap := false) -> void:
	var axis := (b - a).normalized()
	var ref := Vector3.RIGHT if absf(axis.dot(Vector3.UP)) > 0.9 else Vector3.UP
	var u := axis.cross(ref).normalized()
	var v := axis.cross(u).normalized()
	for k in segs:
		var a0 := TAU * k / segs
		var a1 := TAU * (k + 1) / segs
		var d0 := u * cos(a0) + v * sin(a0)
		var d1 := u * cos(a1) + v * sin(a1)
		var p00 := a + d0 * r0
		var p01 := a + d1 * r0
		var p10 := b + d0 * r1
		var p11 := b + d1 * r1
		var n0 := d0
		var n1 := d1
		# Per-vertex smooth normals; winding fixed against the face normal.
		var fn := (d0 + d1).normalized()
		var tris := [[p00, p01, p11, n0, n1, n1], [p00, p11, p10, n0, n1, n0]]
		for t in tris:
			var A: Vector3 = t[0]
			var B: Vector3 = t[1]
			var C: Vector3 = t[2]
			var nA: Vector3 = t[3]
			var nB: Vector3 = t[4]
			var nC: Vector3 = t[5]
			if (B - A).cross(C - A).dot(fn) > 0.0:
				var tmp := B; B = C; C = tmp
				var tn := nB; nB = nC; nC = tn
			st.set_normal(nA); st.set_uv(Vector2(float(k) / segs, 0)); st.add_vertex(A)
			st.set_normal(nB); st.set_uv(Vector2(float(k) / segs, 1)); st.add_vertex(B)
			st.set_normal(nC); st.set_uv(Vector2(float(k) / segs, 1)); st.add_vertex(C)
	if cap:
		for k in segs:
			var a0 := TAU * k / segs
			var a1 := TAU * (k + 1) / segs
			_tri(st, b, b + (u * cos(a0) + v * sin(a0)) * r1, b + (u * cos(a1) + v * sin(a1)) * r1, axis)

## Leaf card: random orientation, normal pointing away from `centre` for soft volumetric light.
static func _card(st: SurfaceTool, pos: Vector3, size: float, centre: Vector3, rng: RandomNumberGenerator, upward := 0.0) -> void:
	var nrm := (pos - centre).normalized()
	nrm = (nrm + Vector3.UP * upward).normalized()
	var r1 := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
	var face := (nrm * 0.6 + r1 * 0.4).normalized()
	var t := face.cross(Vector3.UP if absf(face.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := face.cross(t).normalized()
	var rot := rng.randf() * TAU
	var tt := t * cos(rot) + b * sin(rot)
	var bb := face.cross(tt).normalized()
	var h := size * 0.5
	var p0 := pos - tt * h - bb * h
	var p1 := pos + tt * h - bb * h
	var p2 := pos + tt * h + bb * h
	var p3 := pos - tt * h + bb * h
	for v in [[p0, Vector2(0, 1)], [p1, Vector2(1, 1)], [p2, Vector2(1, 0)], [p0, Vector2(0, 1)], [p2, Vector2(1, 0)], [p3, Vector2(0, 0)]]:
		st.set_normal(((v[0] as Vector3) - centre).normalized().lerp(nrm, 0.5).normalized())
		st.set_uv(v[1])
		st.add_vertex(v[0])

static func _blob(st: SurfaceTool, c: Vector3, r: Vector3, rng: RandomNumberGenerator, detail: int) -> void:
	# Jittered icosahedron (detail 0) or octahedron (detail -1) crown core.
	var verts: Array = []
	var faces: Array = []
	if detail < 0:
		verts = [Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]
		faces = [[0, 2, 4], [0, 4, 3], [0, 3, 5], [0, 5, 2], [1, 4, 2], [1, 3, 4], [1, 5, 3], [1, 2, 5]]
	else:
		var t := (1.0 + sqrt(5.0)) / 2.0
		for p in [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]]:
			verts.append(Vector3(p[0], p[1], p[2]).normalized())
		faces = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
			[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
	var jit: Array = []
	for v in verts:
		jit.append(c + Vector3(v.x * r.x, v.y * r.y, v.z * r.z) * rng.randf_range(0.82, 1.12))
	for f in faces:
		var a: Vector3 = jit[f[0]]
		var b: Vector3 = jit[f[1]]
		var d: Vector3 = jit[f[2]]
		var n := ((a + b + d) / 3.0 - c).normalized()
		_tri(st, a, b, d, n)

# ------------------------------------------------------------------- models
func _broadleaf(seed: int, detailed: bool) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var trunk_h := rng.randf_range(0.36, 0.46)
	var lean := Vector3(rng.randf_range(-0.03, 0.03), 0, rng.randf_range(-0.03, 0.03))
	var crown_c := Vector3(lean.x, trunk_h + rng.randf_range(0.24, 0.3), lean.z)
	var crown_r := Vector3(rng.randf_range(0.25, 0.32), rng.randf_range(0.3, 0.36), rng.randf_range(0.25, 0.32))
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cylinder(bark, Vector3.ZERO, Vector3(lean.x, trunk_h + 0.08, lean.z), 0.032, 0.016, 7 if detailed else 4)
	var clumps: Array = []
	var nclumps := 10 if detailed else 5
	for k in nclumps:
		# Fibonacci-ish spread over an oval crown so the silhouette is round, not flat-topped.
		var fy := 1.0 - 2.0 * (k + 0.5) / nclumps
		var ring := sqrt(maxf(0.0, 1.0 - fy * fy))
		var ang := k * 2.399963 + rng.randf_range(-0.3, 0.3)
		var d := Vector3(cos(ang) * ring, fy * 0.9, sin(ang) * ring)
		var cc := crown_c + Vector3(d.x * crown_r.x, d.y * crown_r.y, d.z * crown_r.z) * rng.randf_range(0.5, 0.72)
		var rc := rng.randf_range(0.13, 0.18)
		clumps.append([cc, rc])
		if detailed and cc.y > trunk_h * 0.9:
			_cylinder(bark, Vector3(lean.x, trunk_h * rng.randf_range(0.7, 1.0), lean.z), cc * Vector3(0.8, 1, 0.8) + Vector3(0, -rc * 0.3, 0), 0.012, 0.004, 4)
	var mesh := ArrayMesh.new()
	bark.commit(mesh)
	mesh.surface_set_material(0, materials["bark"])
	var core := SurfaceTool.new()
	core.begin(Mesh.PRIMITIVE_TRIANGLES)
	for cl in clumps:
		var cr: float = cl[1]
		_blob(core, cl[0], Vector3(cr, cr * 0.85, cr) * (0.62 if detailed else 1.15), rng, -1 if detailed else 0)
	core.commit(mesh)
	mesh.surface_set_material(1, materials["crown"])
	if detailed:
		var leaves := SurfaceTool.new()
		leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
		for cl in clumps:
			var cc: Vector3 = cl[0]
			var rc: float = cl[1]
			for k in 10:
				var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.6, 1), rng.randf_range(-1, 1)).normalized()
				_card(leaves, cc + d * rc * rng.randf_range(0.6, 1.05), rng.randf_range(0.18, 0.26), crown_c, rng, 0.2)
		leaves.commit(mesh)
		mesh.surface_set_material(2, materials["foliage_broad"])
	return mesh

func _conifer(seed: int, detailed: bool) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var mesh := ArrayMesh.new()
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cylinder(bark, Vector3.ZERO, Vector3(0, 0.96, 0), 0.024, 0.004, 6 if detailed else 4)
	bark.commit(mesh)
	mesh.surface_set_material(0, materials["bark"])
	var base_r := rng.randf_range(0.2, 0.26)
	var bottom := rng.randf_range(0.12, 0.2)
	var core := SurfaceTool.new()
	core.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cylinder(core, Vector3(0, bottom, 0), Vector3(0, 1.0, 0), base_r * (0.7 if detailed else 1.0), 0.0, 8 if detailed else 6, false)
	core.commit(mesh)
	mesh.surface_set_material(1, materials["crown_conifer"])
	if detailed:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var tiers := 11
		for t in tiers:
			var f := float(t) / (tiers - 1)
			var y := lerpf(bottom, 0.97, f)
			var r := base_r * pow(1.0 - f, 0.9) + 0.02
			var count := 7 if f < 0.7 else 5
			var off := rng.randf() * TAU
			for k in count:
				var a := off + TAU * k / count + rng.randf_range(-0.2, 0.2)
				var dir := Vector3(cos(a), 0, sin(a))
				var side := Vector3(-dir.z, 0, dir.x)
				var droop := r * rng.randf_range(0.25, 0.45)
				var inner := Vector3(0, y + 0.01, 0) + dir * 0.01
				var outer := Vector3(0, y - droop, 0) + dir * r * rng.randf_range(0.95, 1.15)
				var w_in := r * 0.18
				var w_out := r * 0.75
				var p0 := inner - side * w_in
				var p1 := inner + side * w_in
				var p2 := outer + side * w_out
				var p3 := outer - side * w_out
				var n := (dir * 0.55 + Vector3.UP * 0.85).normalized()
				for v in [[p0, Vector2(0.35, 0.5)], [p1, Vector2(0.65, 0.5)], [p2, Vector2(1, 1)], [p0, Vector2(0.35, 0.5)], [p2, Vector2(1, 1)], [p3, Vector2(0, 1)]]:
					st.set_normal(n)
					st.set_uv(v[1])
					st.add_vertex(v[0])
		st.commit(mesh)
		mesh.surface_set_material(2, materials["foliage_conifer"])
	return mesh

func _bush(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var mesh := ArrayMesh.new()
	var core := SurfaceTool.new()
	core.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var centre := Vector3(0, 0.45, 0)
	for k in 3:
		var cc := centre + Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.05, 0.1), rng.randf_range(-0.2, 0.2))
		var rc := rng.randf_range(0.3, 0.42)
		_blob(core, cc, Vector3(rc, rc * 0.8, rc) * 0.7, rng, -1)
		for j in 7:
			var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.3, 1), rng.randf_range(-1, 1)).normalized()
			_card(leaves, cc + d * rc * 0.8, rng.randf_range(0.4, 0.55), centre, rng, 0.3)
	core.commit(mesh)
	mesh.surface_set_material(0, materials["crown"])
	leaves.commit(mesh)
	mesh.surface_set_material(1, materials["foliage_bush"])
	return mesh

## Low moorland shrubs, normalised to height 1 and roughly a unit footprint.
func _shrub(kind: String, seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var mesh := ArrayMesh.new()
	var core := SurfaceTool.new()
	core.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cards := SurfaceTool.new()
	cards.begin(Mesh.PRIMITIVE_TRIANGLES)
	var centre := Vector3.ZERO
	match kind:
		"heather":
			# Dense, low cushion of upright flowering sprigs.
			_blob(core, Vector3(0, 0.2, 0), Vector3(0.36, 0.24, 0.36), rng, 0)
			for k in 30:
				var a := rng.randf() * TAU
				var rr := sqrt(rng.randf()) * 0.42
				var hh := (1.0 - 0.5 * pow(rr / 0.45, 2.0)) * rng.randf_range(0.75, 1.0)
				var b := Vector3(cos(a) * rr, 0.02, sin(a) * rr)
				for c in 2:
					_tuft(cards, b, hh, rng.randf_range(0.32, 0.46), rng.randf() * PI, centre)
		"lavender":
			# Grey-green mound with tall flower spikes on top.
			_blob(core, Vector3(0, 0.16, 0), Vector3(0.32, 0.22, 0.32), rng, -1)
			for k in 16:
				var a := rng.randf() * TAU
				var rr := sqrt(rng.randf()) * 0.36
				var hh := (1.0 - 0.3 * pow(rr / 0.4, 2.0)) * rng.randf_range(0.7, 1.0)
				var b := Vector3(cos(a) * rr, 0.05, sin(a) * rr)
				for c in 2:
					_tuft(cards, b, hh, rng.randf_range(0.2, 0.3), rng.randf() * PI, centre)
		_:
			# Gorse: rounded, spiny and dense with yellow flowers.
			var gc := Vector3(0, 0.45, 0)
			_blob(core, gc, Vector3(0.42, 0.42, 0.42), rng, 0)
			for k in 30:
				var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.3, 1), rng.randf_range(-1, 1)).normalized()
				_card(cards, gc + d * Vector3(0.42, 0.45, 0.42) * rng.randf_range(0.75, 1.05), rng.randf_range(0.32, 0.45), gc, rng, 0.3)
	core.commit(mesh)
	mesh.surface_set_material(0, materials[kind + "_core"])
	cards.commit(mesh)
	mesh.surface_set_material(1, materials["foliage_" + kind])
	return mesh

## One upright card standing at `base`, leaning slightly outwards from `centre`.
static func _tuft(st: SurfaceTool, base: Vector3, h: float, w: float, yaw: float, centre: Vector3) -> void:
	var out := Vector3(base.x - centre.x, 0, base.z - centre.z)
	var n := Vector3.UP
	if out.length() > 0.01:
		n = (out.normalized() * 0.6 + Vector3.UP).normalized()
	var d := Vector3(cos(yaw), 0, sin(yaw)) * (w * 0.5)
	var top := Vector3.UP * h + out * 0.35
	var p0 := base - d
	var p1 := base + d
	var p2 := base + d + top
	var p3 := base - d + top
	for v in [[p0, Vector2(0, 1)], [p1, Vector2(1, 1)], [p2, Vector2(1, 0)], [p0, Vector2(0, 1)], [p2, Vector2(1, 0)], [p3, Vector2(0, 0)]]:
		st.set_normal(n)
		st.set_uv(v[1])
		st.add_vertex(v[0])

## Painted sprig texture for the shrub cards: stems with heather bells, lavender spikes or gorse flowers.
static func _sprig_texture(kind: String, seed: int) -> ImageTexture:
	var S := 128
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var stem := Color(0.30, 0.24, 0.16)
	var leaf := Color(0.22, 0.30, 0.12)
	var flowers := [Color(0.66, 0.36, 0.62), Color(0.78, 0.48, 0.72), Color(0.56, 0.28, 0.54)]
	var bg := Color(0.45, 0.30, 0.42, 0.0)
	if kind == "lavender":
		stem = Color(0.42, 0.50, 0.36)
		leaf = Color(0.50, 0.58, 0.44)
		flowers = [Color(0.48, 0.40, 0.80), Color(0.58, 0.48, 0.88), Color(0.40, 0.33, 0.70)]
		bg = Color(0.45, 0.42, 0.62, 0.0)
	elif kind == "gorse":
		stem = Color(0.16, 0.24, 0.07)
		leaf = Color(0.20, 0.33, 0.09)
		flowers = [Color(0.97, 0.82, 0.16), Color(1.0, 0.89, 0.32), Color(0.93, 0.72, 0.10)]
		bg = Color(0.32, 0.38, 0.10, 0.0)
	img.fill(bg)  # transparent texels carry a matching colour so mipmaps don't darken the edges
	var stems := 7 if kind == "lavender" else 10
	for k in stems:
		var x0 := rng.randf_range(S * 0.3, S * 0.7)
		var spread := 0.12 if kind == "lavender" else 0.3
		var x1 := x0 + rng.randf_range(-S * spread, S * spread)
		var top := rng.randf_range(S * 0.04, S * 0.28)
		var steps := int(S - top)
		for yy in steps:
			var t := float(yy) / steps
			var x := lerpf(x0, x1, t * t)
			var y := float(S - 1 - yy)
			_dot(img, x, y, 1.0, stem)
			if kind == "heather":
				if t > 0.22 and rng.randf() < 0.6:
					var fc: Color = flowers[rng.randi() % flowers.size()] if rng.randf() < 0.72 else leaf
					_dot(img, x + rng.randf_range(-5, 5), y, rng.randf_range(1.5, 2.6), fc)
			elif kind == "lavender":
				if t > 0.66:
					_dot(img, x + rng.randf_range(-2.5, 2.5), y, rng.randf_range(2.0, 2.9), flowers[rng.randi() % flowers.size()])
				elif rng.randf() < 0.1:
					_dot(img, x + rng.randf_range(-4, 4), y, 1.6, leaf)
			else:
				if rng.randf() < 0.55:
					_dot(img, x + rng.randf_range(-6, 6), y, 1.5, leaf)
				if t > 0.2 and rng.randf() < 0.2:
					_dot(img, x + rng.randf_range(-6, 6), y, rng.randf_range(2.0, 2.7), flowers[rng.randi() % flowers.size()])
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

static func _dot(img: Image, cx: float, cy: float, r: float, col: Color) -> void:
	for yy in range(int(cy - r), int(cy + r) + 1):
		for xx in range(int(cx - r), int(cx + r) + 1):
			if xx >= 0 and yy >= 0 and xx < img.get_width() and yy < img.get_height() and Vector2(xx - cx, yy - cy).length() <= r:
				img.set_pixel(xx, yy, col)

func _rock(seed: int) -> ArrayMesh:
	var fn := FastNoiseLite.new()
	fn.seed = seed
	fn.frequency = 1.6
	fn.fractal_octaves = 3
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Subdivided icosahedron, displaced and flattened underneath.
	var t := (1.0 + sqrt(5.0)) / 2.0
	var verts: Array = []
	for p in [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]]:
		verts.append(Vector3(p[0], p[1], p[2]).normalized())
	var faces: Array = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
	for s in 2:
		var nf: Array = []
		var cache := {}
		for f in faces:
			var m: Array = []
			for e in [[f[0], f[1]], [f[1], f[2]], [f[2], f[0]]]:
				var key := mini(e[0], e[1]) * 10000 + maxi(e[0], e[1])
				if not cache.has(key):
					verts.append(((verts[e[0]] as Vector3) + (verts[e[1]] as Vector3)).normalized())
					cache[key] = verts.size() - 1
				m.append(cache[key])
			nf.append_array([[f[0], m[0], m[2]], [f[1], m[1], m[0]], [f[2], m[2], m[1]], [m[0], m[1], m[2]]])
		faces = nf
	var disp: Array = []
	for v in verts:
		var p: Vector3 = v * (0.5 + 0.16 * fn.get_noise_3dv(v * 1.3))
		if p.y < -0.12:
			p.y = -0.12 + (p.y + 0.12) * 0.35
		disp.append(p)
	for f in faces:
		var a: Vector3 = disp[f[0]]
		var b: Vector3 = disp[f[1]]
		var c: Vector3 = disp[f[2]]
		_tri(st, a, b, c, ((a + b + c) / 3.0).normalized())
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["rock"])
	return mesh

## A crag outcrop for steep roadside ground, in the unit box (x -0.5..0.5 along the crag, y 0..1 up,
## z -0.5..0.5 with +z the face, towards the road). After the owner's photo of an upland crag
## (17 Nov 2026): upright faces split by vertical joints into columns that jut and recede by their
## own amounts, a ragged top (each column its own height, the ends lowest), a few small horizontal
## fractures, the face leaning back a little. Smooth-shaded so the columns read as weathered rock,
## not boxes. The ends curve back so overlapping outcrops blend; back and bottom are buried.
func _crag(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var fn := FastNoiseLite.new()
	fn.seed = seed
	fn.frequency = 1.0
	# Columns between vertical joints: widths summing to 1.
	var widths: Array = []
	var tot := 0.0
	while tot < 1.0:
		var wv := rng.randf_range(0.06, 0.16)
		widths.append(wv)
		tot += wv
	for k in widths.size():
		widths[k] = float(widths[k]) / tot
	# Knots across x: each column gives a few knots on its face; each joint a narrow inset knot.
	var kx: Array = []      # x
	var kz: Array = []      # face z
	var ky: Array = []      # top height
	var x0 := -0.5
	var nc := widths.size()
	for ci in nc:
		var wv: float = widths[ci]
		var xc := (x0 + wv * 0.5 + 0.5)             # 0..1 position of the column's middle
		var endk := pow(absf(xc * 2.0 - 1.0), 2.2)
		var jut := rng.randf_range(-0.14, 0.05)
		var top := rng.randf_range(0.75, 1.0) * (1.0 - 0.3 * endk)
		var steps := 3
		for k in steps:
			var f := (float(k) + 0.5) / steps
			kx.append(x0 + wv * (0.08 + 0.84 * f))
			kz.append(lerpf(0.42 + jut + rng.randf_range(-0.02, 0.02), -0.5, endk))
			ky.append(top * (1.0 - 0.06 * absf(f - 0.5) * 2.0) + rng.randf_range(-0.015, 0.015))
		x0 += wv
		if ci < nc - 1:
			# The joint: a narrow cleft between this column and the next.
			kx.append(x0)
			var zj: float = minf(float(kz[kz.size() - 1]), 0.42 + rng.randf_range(-0.14, 0.05))
			kz.append(zj - rng.randf_range(0.07, 0.14))
			ky.append(float(ky[ky.size() - 1]) * rng.randf_range(0.8, 0.95))
	# Close the ends at the back.
	kx.push_front(-0.5); kz.push_front(-0.5); ky.push_front(0.35)
	kx.append(0.5); kz.append(-0.5); ky.append(0.35)
	var w := kx.size()
	var nrow := 8
	var rows: Array = []
	for j in nrow + 1:
		var t := float(j) / nrow
		var row := PackedVector3Array()
		for c in w:
			var top: float = ky[c]
			var yy := t * top
			var z: float = kz[c] - 0.06 * t                       # leans back
			z += 0.025 * fn.get_noise_2d(float(kx[c]) * 6.0, yy * 5.0)
			# small horizontal fractures: the face steps in a little above them
			z -= 0.03 * floorf(yy * 3.0 + 0.3 * fn.get_noise_1d(float(kx[c]) * 3.0)) / 3.0
			row.append(Vector3(float(kx[c]), yy, z))
		rows.append(row)
	# Over the ragged top and back into the slope.
	var last: PackedVector3Array = rows[nrow]
	for k in range(1, 4):
		var f := float(k) / 3.0
		var row := PackedVector3Array()
		for c in w:
			var p: Vector3 = last[c]
			var yy := p.y + 0.05 * sin(f * PI * 0.5) * (1.0 - f) + 0.02 * fn.get_noise_2d(p.x * 8.0, f * 3.0) - 0.08 * f * f
			row.append(Vector3(p.x, yy, lerpf(p.z, -0.5, f * f * 0.6 + f * 0.4)))
		rows.append(row)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in rows:
		for v in (row as PackedVector3Array):
			st.add_vertex(v)
	for j in rows.size() - 1:
		for c in w - 1:
			var p00 := j * w + c
			var p10 := p00 + 1
			var p01 := p00 + w
			var p11 := p01 + 1
			# Godot's front faces are clockwise seen from outside (+z / up).
			st.add_index(p00); st.add_index(p11); st.add_index(p10)
			st.add_index(p00); st.add_index(p01); st.add_index(p11)
	st.generate_normals()
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["crag"])
	return mesh

func _wall() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var L := 0.51
	# Battered (tapering) wall with a capping course.
	var b0 := 0.5
	var t0 := 0.33
	var top := 0.86
	var pts := [Vector3(-L, 0, -b0), Vector3(L, 0, -b0), Vector3(L, top, -t0), Vector3(-L, top, -t0),
		Vector3(-L, 0, b0), Vector3(L, 0, b0), Vector3(L, top, t0), Vector3(-L, top, t0)]
	var sn := Vector3(0, b0 - t0, -top).normalized()
	_quad(st, pts[0], pts[1], pts[2], pts[3], sn)
	_quad(st, pts[5], pts[4], pts[7], pts[6], Vector3(0, sn.y, -sn.z))
	_quad(st, pts[4], pts[0], pts[3], pts[7], Vector3.LEFT)
	_quad(st, pts[1], pts[5], pts[6], pts[2], Vector3.RIGHT)
	_box(st, Vector3(-L, top, -0.4), Vector3(L, 1.0, 0.4))
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["wall"])
	return mesh

## Straight-sided garden wall with an overhanging coping (unit box; the builder scales it).
func _garden_wall() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(-0.505, 0, -0.38), Vector3(0.505, 0.88, 0.38))
	_box(st, Vector3(-0.51, 0.88, -0.5), Vector3(0.51, 1.0, 0.5))
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["garden_wall"])
	return mesh

## Front-garden gate pier (builder `_gatepost(brick=True)`, scaled 0.42 x 1.15 x 0.42, base 0.1 m in the
## ground): a square brick body (0.34 m: one and a half bricks), a cap slab overhanging it all round and a
## shallow weathered top. It used to be the garden-wall mesh, whose coping overhangs only front and back.
const PIER_CAP_Y := 0.85      # local height of the cap's underside (props.gdshader coping_y)
const PIER_CAP_TOP := 0.93    # top of the cap slab's sides, where the weathered top starts (cap_top)

func _garden_pier() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(-0.4, 0, -0.4), Vector3(0.4, PIER_CAP_Y, 0.4))
	_box(st, Vector3(-0.5, PIER_CAP_Y, -0.5), Vector3(0.5, PIER_CAP_TOP, 0.5))
	var apex := Vector3(0, 1.0, 0)
	var rim := [Vector3(-0.5, PIER_CAP_TOP, -0.5), Vector3(0.5, PIER_CAP_TOP, -0.5),
		Vector3(0.5, PIER_CAP_TOP, 0.5), Vector3(-0.5, PIER_CAP_TOP, 0.5)]
	for i in 4:
		var a: Vector3 = rim[i]
		var b: Vector3 = rim[(i + 1) % 4]
		var n := (b - a).cross(apex - a).normalized()
		_tri(st, a, b, apex, n if n.y > 0.0 else -n)    # each slope faces out and up
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["garden_pier"])
	return mesh

## Untrimmed country hedgerow section (unit box; the builder stretches it along the boundary):
## a lumpy body of overlapping mounds, leaf cards all over it and sprigs poking out of the top.
## The ends overlap the neighbouring sections so a run reads as one continuous hedge.
func _hedge(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var mesh := ArrayMesh.new()
	var core := SurfaceTool.new()
	core.begin(Mesh.PRIMITIVE_TRIANGLES)
	var mounds: Array = []
	for k in 4:
		var c := Vector3(-0.42 + 0.28 * k + rng.randf_range(-0.06, 0.06), rng.randf_range(0.4, 0.52), rng.randf_range(-0.05, 0.05))
		var r := Vector3(rng.randf_range(0.26, 0.34), rng.randf_range(0.42, 0.55), rng.randf_range(0.36, 0.44))
		mounds.append([c, r])
		_blob(core, c, r * 0.9, rng, 0)
	core.commit(mesh)
	mesh.surface_set_material(0, materials["hedge_core"])
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 64:
		var m: Array = mounds[rng.randi() % mounds.size()]
		var c: Vector3 = m[0]
		var r: Vector3 = m[1]
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.35, 1), rng.randf_range(-1, 1)).normalized()
		var p := c + Vector3(d.x * r.x, d.y * r.y, d.z * r.z) * rng.randf_range(0.85, 1.1)
		_card(leaves, p, rng.randf_range(0.26, 0.4), c, rng, 0.25)
	# Long, untrimmed shoots above the top line.
	for k in 7:
		var p := Vector3(rng.randf_range(-0.45, 0.45), rng.randf_range(0.95, 1.12), rng.randf_range(-0.2, 0.2))
		_card(leaves, p, rng.randf_range(0.22, 0.32), Vector3(p.x, 0.6, 0), rng, 0.6)
	leaves.commit(mesh)
	mesh.surface_set_material(1, materials["foliage_hedge"])
	return mesh

## Post-and-wire field fence in the unit box (stretched over each builder piece): a wooden post
## at each end and one in the middle, stock netting below and two strands of wire above.
func _wire_fence() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for px in [-0.5, 0.0, 0.5]:
		_box(st, Vector3(px - 0.02, 0, -0.5), Vector3(px + 0.02, 1.0, 0.5))
	var posts := ArrayMesh.new()
	st.commit(posts)
	posts.surface_set_material(0, materials["wood"])
	var sw := SurfaceTool.new()
	sw.begin(Mesh.PRIMITIVE_TRIANGLES)
	for wy in [0.1, 0.28, 0.46, 0.64, 0.8, 0.93]:
		_box(sw, Vector3(-0.5, wy, -0.08), Vector3(0.5, wy + 0.012, 0.08))
	for k in 9:
		var wx := -0.5 + (k + 0.5) / 9.0
		_box(sw, Vector3(wx - 0.004, 0.1, -0.08), Vector3(wx + 0.004, 0.65, 0.08))
	sw.commit(posts)
	posts.surface_set_material(1, materials["wire"])
	return posts

## Five-bar field gate in a unit frame: hinge stile at x = 0, latch stile at x = 1, y 0..1 tall,
## 0.07 thick in z (the builder stretches x over the opening and y to the gate height).
func _field_gate() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const T := 0.035
	_box(st, Vector3(0.0, 0.04, -T), Vector3(0.035, 1.0, T))       # hinge stile (heavier)
	_box(st, Vector3(0.975, 0.04, -T), Vector3(1.0, 0.97, T))      # latch stile
	_box(st, Vector3(0.48, 0.06, -T * 0.8), Vector3(0.5, 0.95, T * 0.8))   # middle upright
	var rails := [[0.07, 0.14], [0.28, 0.34], [0.47, 0.53], [0.66, 0.72], [0.88, 1.0]]
	for r in rails:
		_box(st, Vector3(0.0, r[0], -T * 0.85), Vector3(1.0, r[1], T * 0.85))
	# Diagonal brace from the foot of the hinge stile up to the top rail.
	var a := Vector3(0.03, 0.1, 0)
	var b := Vector3(0.62, 0.9, 0)
	var dir := (b - a).normalized()
	var up := Vector3(-dir.y, dir.x, 0) * 0.03
	var z := Vector3(0, 0, T * 0.8)
	var pts := [a - up - z, a + up - z, b + up - z, b - up - z, a - up + z, a + up + z, b + up + z, b - up + z]
	for q in [[0, 1, 2, 3, Vector3(0, 0, -1)], [5, 4, 7, 6, Vector3(0, 0, 1)], [1, 5, 6, 2, Vector3(-dir.y, dir.x, 0)],
			[4, 0, 3, 7, Vector3(dir.y, -dir.x, 0)]]:
		_quad(st, pts[q[0]], pts[q[1]], pts[q[2]], pts[q[3]], q[4])
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["wood"])
	return mesh

## Wooden step stile in a unit frame like the gate (x 0..1 across the gap, y 0..1 = 1.05 m), with
## a step board sticking out 0.3 m on both sides (z in metres).
func _stile() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for px in [0.08, 0.92]:
		_box(st, Vector3(px - 0.04, 0.0, -0.05), Vector3(px + 0.04, 1.0, 0.05))
	_box(st, Vector3(0.0, 0.86, -0.04), Vector3(1.0, 0.93, 0.04))      # top rail
	_box(st, Vector3(0.0, 0.5, -0.03), Vector3(1.0, 0.56, 0.03))       # middle rail
	_box(st, Vector3(0.12, 0.33, -0.32), Vector3(0.88, 0.38, 0.32))    # step
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["wood"])
	return mesh

## Grazing sheep (about 1.2 m long) or cow (about 2.3 m), facing +Z: a woolly / solid barrel body
## tinted by the instance colour, darker head and legs.
func _animal(cow: bool) -> ArrayMesh:
	var k := 1.85 if cow else 1.0
	var body := SurfaceTool.new()
	body.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := 0.4 if cow else 0.27
	_cylinder(body, Vector3(0, 0.62 * k, -0.48 * k), Vector3(0, 0.62 * k, 0.42 * k), r, r * 0.92, 10, true)
	if not cow:   # fleece bulk
		_cylinder(body, Vector3(0, 0.7, -0.38), Vector3(0, 0.7, 0.3), 0.27, 0.25, 10, true)
	var mesh := ArrayMesh.new()
	body.commit(mesh)
	var mb: ShaderMaterial = _props(0, Color(1, 1, 1), _tex_ref)
	mesh.surface_set_material(0, mb)
	var dark := SurfaceTool.new()
	dark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lr := 0.065 if cow else 0.035
	var lh := 0.5 * k if cow else 0.42
	for lx in [-1.0, 1.0]:
		for lz in [-0.36 * k, 0.3 * k]:
			_cylinder(dark, Vector3(lx * r * 0.55, 0.0, lz), Vector3(lx * r * 0.55, lh, lz), lr, lr, 6, false)
	# Head down to graze or up, neck forward.
	var hz := 0.42 * k
	_box(dark, Vector3(-0.08 * k, 0.38 * k, hz), Vector3(0.08 * k, 0.6 * k, hz + 0.26 * k))
	if cow:
		_cylinder(dark, Vector3(-0.1, 1.1, hz + 0.15), Vector3(-0.22, 1.18, hz + 0.12), 0.03, 0.01, 5, false)
		_cylinder(dark, Vector3(0.1, 1.1, hz + 0.15), Vector3(0.22, 1.18, hz + 0.12), 0.03, 0.01, 5, false)
	dark.commit(mesh)
	mesh.surface_set_material(1, _props(0, Color(0.32, 0.3, 0.28) if not cow else Color(0.8, 0.8, 0.8), _tex_ref))
	return mesh

## Royal Mail pillar box (1.5 m, red with a black base), or a lamp box on a post.
func _post_box(lamp: bool) -> ArrayMesh:
	var red := SurfaceTool.new()
	red.begin(Mesh.PRIMITIVE_TRIANGLES)
	if lamp:
		_box(red, Vector3(-0.16, 1.0, -0.1), Vector3(0.16, 1.42, 0.12))
	else:
		_cylinder(red, Vector3(0, 0.12, 0), Vector3(0, 1.32, 0), 0.25, 0.25, 14, false)
		_cylinder(red, Vector3(0, 1.32, 0), Vector3(0, 1.46, 0), 0.29, 0.22, 14, true)
	var mesh := ArrayMesh.new()
	red.commit(mesh)
	mesh.surface_set_material(0, _props(0, Color(0.72, 0.03, 0.03), _tex_ref))
	var blk := SurfaceTool.new()
	blk.begin(Mesh.PRIMITIVE_TRIANGLES)
	if lamp:
		_box(blk, Vector3(-0.04, 0.0, -0.04), Vector3(0.04, 1.02, 0.04))
		_box(blk, Vector3(-0.1, 1.27, 0.12), Vector3(0.1, 1.29, 0.125))
	else:
		_cylinder(blk, Vector3(0, 0, 0), Vector3(0, 0.12, 0), 0.27, 0.26, 14, false)
		_box(blk, Vector3(-0.12, 1.08, 0.245), Vector3(0.12, 1.11, 0.26))   # posting slot
	blk.commit(mesh)
	mesh.surface_set_material(1, _props(0, Color(0.04, 0.04, 0.04), _tex_ref))
	return mesh

## Yellow council grit bin (0.85 x 0.65 x 0.7 m) with a sloping lid.
func _grit_bin() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(-0.42, 0, -0.32), Vector3(0.42, 0.6, 0.32))
	_box(st, Vector3(-0.45, 0.6, -0.36), Vector3(0.45, 0.66, 0.36))
	_box(st, Vector3(-0.45, 0.66, -0.36), Vector3(0.45, 0.72, 0.1))
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, _props(0, Color(0.85, 0.66, 0.05), _tex_ref))
	return mesh

## Snow pole: 2 m edge marker with red and white bands.
func _snow_pole() -> ArrayMesh:
	var red := SurfaceTool.new()
	red.begin(Mesh.PRIMITIVE_TRIANGLES)
	var white := SurfaceTool.new()
	white.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b in 8:
		var st: SurfaceTool = red if b % 2 == 0 else white
		_box(st, Vector3(-0.025, b * 0.25, -0.025), Vector3(0.025, (b + 1) * 0.25, 0.025))
	var mesh := ArrayMesh.new()
	red.commit(mesh)
	mesh.surface_set_material(0, _props(0, Color(0.75, 0.06, 0.05), _tex_ref))
	white.commit(mesh)
	mesh.surface_set_material(1, _props(0, Color(0.92, 0.92, 0.9), _tex_ref))
	return mesh

func _fence_rail() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(-0.5, 0.42, -0.5), Vector3(0.5, 0.52, 0.5))
	_box(st, Vector3(-0.5, 0.80, -0.5), Vector3(0.5, 0.92, 0.5))
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["wood"])
	return mesh

func _box_mesh(mn: Vector3, mx: Vector3, mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, mn, mx)
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, mat)
	return mesh

## Hipped roof (bungalows, semis, flats): the ridge is the middle 40% of the length and every side
## slopes. Same unit box as _roof (ridge along X), so the builder places it the same way.
func _roof_hip() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(-0.5, 0, -0.5)
	var b := Vector3(0.5, 0, -0.5)
	var c := Vector3(0.5, 0, 0.5)
	var d := Vector3(-0.5, 0, 0.5)
	var r0 := Vector3(-0.2, 1, 0)
	var r1 := Vector3(0.2, 1, 0)
	_quad(st, a, b, r1, r0, Vector3(0, 0.5, -1).normalized())
	_quad(st, c, d, r0, r1, Vector3(0, 0.5, 1).normalized())
	_tri(st, a, r0, d, Vector3(-1, 0.5, 0).normalized())
	_tri(st, b, c, r1, Vector3(1, 0.5, 0).normalized())
	_quad(st, a, d, c, b, Vector3.DOWN)
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["roof"])
	return mesh

func _roof() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(-0.5, 0, -0.5)
	var b := Vector3(0.5, 0, -0.5)
	var c := Vector3(0.5, 0, 0.5)
	var d := Vector3(-0.5, 0, 0.5)
	var r0 := Vector3(-0.5, 1, 0)
	var r1 := Vector3(0.5, 1, 0)
	_quad(st, a, b, r1, r0, Vector3(0, 0.5, -1).normalized())
	_quad(st, c, d, r0, r1, Vector3(0, 0.5, 1).normalized())
	_tri(st, a, r0, d, Vector3.LEFT)
	_tri(st, b, c, r1, Vector3.RIGHT)
	_quad(st, a, d, c, b, Vector3.DOWN)
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, materials["roof"])
	return mesh
