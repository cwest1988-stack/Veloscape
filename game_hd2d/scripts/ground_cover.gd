class_name GroundCover
extends Node3D
## Dense grass clumps, ferns and weeds along the verges near the rider. Rebuilt as you ride.

const FOLIAGE := preload("res://shaders/foliage.gdshader")

var world: WorldData
var grass_mmi: MultiMeshInstance3D
var plant_mmis: Array = []
var plant_flowers: Array = []   # per plant model: does it flower (hidden out of season)?
var plant_meshes: Array = []
var _center_s := -1e9
var behind := 50.0
var ahead := 220.0
var density := 1.0
# Roadside grass clumps (owner, 14 Nov 2026: "starts short and gradually gets longer as it moves away
# from the road"): the model clump replaces the tall verge cards, VERGE_H_MIN tall at the tarmac,
# growing to VERGE_H_MAX at VERGE_REACH metres out.
var verge_mmis: Array = []
const VERGE_PER_STEP := 4        # clumps per side per step (0.3 m / density)
const TOWN_VERGE_PER_STEP := 5   # short clumps per side per step on a town grass verge
const VERGE_REACH := 2.3         # m beyond the road edge where the clumps reach full height
const VERGE_H_MIN := 0.10        # m tall at the tarmac
const VERGE_H_MAX := 0.95        # m tall at VERGE_REACH (as tall as the old long verge grass)
## BLADES true = no clumps or card tufts on verges / fields (the old blade carpet itself was removed 6 Dec 2026).
const BLADES := true
var blades_on := true      # the quality preset's "blades" (the lite build has no grass carpet)
const ROCK_NY := 0.707           # cos 45 deg: steeper roadside ground is bare rock (build.py ROCK_GROUND_DEG)
const BLADE_REACH := 16.0        # m beyond the road edge (verge and field)
const BLADE_CHUNK := 16.0        # m of road per blade node
var season := 1.5   # 0 spring .. 3 winter, set by main._apply_season / _step_season
const HdGrass := preload("res://scripts/hd_grass.gd")
var hd_grass = null      # HdGrass (HD-2D verge and field grass)
const JB := preload("res://scripts/junction_box.gd")
var _all_boxes := PackedInt32Array()   # every junction box (for JB.cover_box)
const FIELD_EXTRA := 12         # more field clumps per side per step (a 3D blanket, not tufts)
const FIELD_REACH := 18.0        # m beyond the boundary the field grass reaches
const VERGE_NEAR := 28.0         # m: detailed clump within this, simplified beyond
const VERGE_FAR := 110.0         # m: none beyond

func setup(w: WorldData, tex: SharedTextures, models: CustomModels, preset: Dictionary) -> void:
	world = w
	# what may grow inside the junction boxes' circles (junction_box.gd; road.gd has laid the boxes out by now)
	JB.cover_prepare(w)
	_all_boxes = PackedInt32Array(range(w.junction_boxes.size()))
	for c in get_children():
		c.queue_free()
	plant_mmis.clear()
	density = clampf(Settings.lod_for("cover", preset), 0.5, 1.5)
	blades_on = false      # HD-2D: grass is painted on the ground (pixel tufts to come), no blade carpet
	# HD-2D verge and field grass (hd_grass.gd, 29 Nov 2026; --no-hd-grass turns it off)
	hd_grass = null
	if HdGrass.enabled:
		hd_grass = HdGrass.new()
		if hd_grass.setup(w):
			add_child(hd_grass)
		else:
			hd_grass = null
	grass_mmi = MultiMeshInstance3D.new()
	grass_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _grass_mesh(tex)
	grass_mmi.multimesh = mm
	add_child(grass_mmi)
	plant_meshes = models.variants.get("ground_cover", []).map(func(x): return x["near"])
	plant_flowers = models.variants.get("ground_cover", []).map(func(x):
		var nm := str(x["name"]).to_lower()
		return nm.contains("clover") or nm.contains("senacio") or nm.contains("ragwort"))
	for m in plant_meshes:
		var pm := MultiMeshInstance3D.new()
		var pmm := MultiMesh.new()
		pmm.transform_format = MultiMesh.TRANSFORM_3D
		pmm.mesh = m
		pm.multimesh = pmm
		pm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(pm)
		plant_mmis.append(pm)
	# Roadside grass clumps (models.gd slot verge_grass): a near and a far level sharing one buffer.
	verge_mmis.clear()
	if models.has("verge_grass"):
		var v: Dictionary = models.variants["verge_grass"][0]
		for lod in ["near", "far"]:
			var vm := MultiMeshInstance3D.new()
			var vmm := MultiMesh.new()
			vmm.transform_format = MultiMesh.TRANSFORM_3D
			vmm.use_colors = true
			var mesh: ArrayMesh = v[lod]
			for si in mesh.get_surface_count():
				var mat := mesh.surface_get_material(si) as ShaderMaterial
				if mat != null:
					mat.set_shader_parameter("instance_tint", true)   # colour variety per clump
			vmm.mesh = mesh
			vm.multimesh = vmm
			vm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if lod == "near":
				vm.visibility_range_end = VERGE_NEAR
				vm.visibility_range_end_margin = 4.0
			else:
				vm.visibility_range_begin = VERGE_NEAR
				vm.visibility_range_end = VERGE_FAR
				vm.visibility_range_end_margin = 15.0
			vm.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			add_child(vm)
			verge_mmis.append(vm)
	_center_s = -1e9
	_chunks.clear()

## Junction boxes (5 Dec 2026): inside a box's circle things grow up to its kerbs (junction_box.gd cover_box /
## cover_ok; `wide`: COVER_WIDE clear of the tarmac, for clumps, blade patches and plants), and not at all in a town box
## (town verges follow the ribbon's pavement, which a box hides). Outside every circle: true. (Was: never in a circle.)
func _box_clear(x: float, z: float, town: bool, wide := true) -> bool:
	if _all_boxes.is_empty():
		return true
	var k := JB.cover_box(world, _all_boxes, x, z)
	return k < 0 or (not town and JB.cover_ok(world, k, x, z, wide))

## The box whose circle itself holds (x, z) (where the ribbon's verge is not drawn), or -1.
func _circle_box(x: float, z: float) -> int:
	if _all_boxes.is_empty():
		return -1
	var k := JB.cover_box(world, _all_boxes, x, z)
	return k if k >= 0 and JB.cover_inside(world, k, x, z) else -1

## Ground height h at (x, z), or inside a box's circle the box's verge band where that stands above the ground
## (JB.cover_y; NAN = nothing to stand on).
func _box_y(x: float, z: float, h: float) -> float:
	var k := _circle_box(x, z)
	return h if k < 0 else JB.cover_y(world, k, x, z, h)

## Roadside grass and plants follow the rider in chunks of BLADE_CHUNK metres of road (19 Nov 2026,
## owner: "its a bit jumpy and not very smooth"). The whole 270 m window used to be rebuilt in one go
## every 35 m of riding - about 100 ms, a visible jolt every 4-5 s. Now each chunk is built once (on
## the main thread, nearest the rider first, at most CHUNK_MS a frame; the window reaches well beyond
## the 64 m the grass is drawn to, so new chunks are ready before they come into view), kept while it
## is in the window, and dropped behind. The same points as before: every generator is seeded per
## route distance on a grid that does not depend on where the window starts.
const CHUNK_MS := 3.0
var _chunks := {}       # chunk index -> {grass, verge, plants: [per kind], nodes: [blade near, far]}

func update(s: float) -> void:
	if world == null:
		return
	if hd_grass != null:
		hd_grass.update(s)
	# On a second pass over a road (the way back of an out-and-back) the verge is the first pass's:
	# grown from the same samples, which know where the pavements and side roads are.
	var fp := world.first_pass(s)
	s = fp.x
	# (riding the first pass's samples backwards, "ahead" is towards lower distances)
	var a := s - (behind if fp.y > 0.0 else ahead)
	var b := s + (ahead if fp.y > 0.0 else behind)
	var here := int(floorf(s / BLADE_CHUNK))
	# The chunks wanted, with how far each is from the rider. Round a loop the window runs on across the
	# lap line (chunk numbers wrap): clamped to the route, there was no grass ahead before the line, and
	# crossing it dropped every chunk and rebuilt the whole window in one frame (a jolt every lap).
	var want := {}
	if world.closed:
		var nch := maxi(1, int(ceilf(world.length / BLADE_CHUNK)))
		for c in range(int(floorf(a / BLADE_CHUNK)), int(floorf(b / BLADE_CHUNK)) + 1):
			var rc := posmod(c, nch)
			want[rc] = mini(int(want.get(rc, 1 << 30)), absi(c - here))
	else:
		for c in range(int(floorf(maxf(0.0, a) / BLADE_CHUNK)), int(floorf(minf(world.length, b) / BLADE_CHUNK)) + 1):
			want[c] = absi(c - here)
	var changed := false
	for c in _chunks.keys():
		if not want.has(c):
			_drop_chunk(c)
			changed = true
	var order: Array = []
	for c in want:
		if not _chunks.has(c):
			order.append(c)
	order.sort_custom(func(p, q): return int(want[p]) < int(want[q]))
	var first := _chunks.is_empty()       # a new ride or a jump: fill the whole window at once
	var t0 := Time.get_ticks_usec()
	for c in order:
		if not first and changed and (Time.get_ticks_usec() - t0) / 1000.0 > CHUNK_MS:
			break
		_chunks[c] = _build_chunk(c)
		changed = true
	if changed:
		_apply_shared()

func _drop_chunk(c: int) -> void:
	_chunks.erase(c)

## One chunk: its grass / verge / plant buffers (joined with the others by _apply_shared).
func _build_chunk(c: int) -> Dictionary:
	var s0 := maxf(c * BLADE_CHUNK, world.own_lo)        # (a journey section: only its own stretch)
	var s1 := minf(minf((c + 1) * BLADE_CHUNK, world.length), world.own_hi)
	if s1 <= s0:
		s1 = s0
	var out := _chunk_cover(s0, s1)
	return out

## The grass, verge and plant MultiMeshes are one node each: their buffers are the chunks' joined.
func _apply_shared() -> void:
	var keys := _chunks.keys()
	keys.sort()
	var grass := PackedFloat32Array()
	var verge := PackedFloat32Array()
	var plants: Array = []
	for k in plant_mmis.size():
		plants.append(PackedFloat32Array())
	for c in keys:
		var ch: Dictionary = _chunks[c]
		grass.append_array(ch["grass"])
		verge.append_array(ch["verge"])
		for k in plant_mmis.size():
			var pk: PackedFloat32Array = plants[k]
			pk.append_array(ch["plants"][k])
			plants[k] = pk
	var mm := grass_mmi.multimesh
	mm.instance_count = grass.size() / 16
	if mm.instance_count > 0:
		mm.buffer = grass
	for vm in verge_mmis:
		var vmm: MultiMesh = (vm as MultiMeshInstance3D).multimesh
		vmm.instance_count = verge.size() / 16
		if vmm.instance_count > 0:
			vmm.buffer = verge
	for k in plant_mmis.size():
		var pmm: MultiMesh = plant_mmis[k].multimesh
		var buf: PackedFloat32Array = plants[k]
		pmm.instance_count = buf.size() / 12
		if pmm.instance_count > 0:
			pmm.buffer = buf

## Grass clumps, verge clumps and plants between route distances s0 and s1 (the old window loop).
func _chunk_cover(s0: float, s1: float) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	var grass := PackedFloat32Array()
	var verge := PackedFloat32Array()
	var use_verge := not verge_mmis.is_empty() and not BLADES   # blades replace the clumps
	var plants: Array = []
	for k in plant_mmis.size():
		plants.append(PackedFloat32Array())
	var step := 0.3 / density
	var arms := world.arms_between(s0, s1)   # side-road footprints near this stretch
	var d := ceilf(s0 / step) * step
	while d < s1:
		rng.seed = int(d * 10.0) * 7919 + 13
		if world.on_bridge(d):
			d += step   # no verge on a bridge (the ground below is the river channel)
			continue
		var pose := world.pose_at(d)
		var flat: Vector3 = pose["flat_forward"]
		var right := flat.cross(Vector3.UP)
		var hw: float = pose["half_width"]
		var base: Vector3 = pose["pos"]
		for side in [-1.0, 1.0]:
			# Roadside zone: towns get a few kerbside tufts and pavement, woods get more ferns.
			var zone := world.zone_at(d, side)
			var town := zone == WorldData.ZONE_TOWN
			var moor := zone == WorldData.ZONE_UPLAND
			# A pavement outside a town (the one-sided footway at a village's edge): no grass on it.
			# The verge grass used to grow straight through its paving.
			var paved := not town and world.pavement_at(d, side)
			var plant_rate := 0.0 if town else (2.0 if zone == WorldData.ZONE_FOREST else (0.6 if moor else 1.0))
			var clumps := 7 + (FIELD_EXTRA if not (town or moor) else 0)
			if town:
				# odd tuft at the kerb, about one per 6 m - none where there's a pavement (3D clumps
				# would stand on the paving)
				clumps = 1 if rng.randf() < 0.05 and not world.pavement_at(d, side) else 0
			elif moor:
				clumps = 3 if rng.randf() < 0.4 else 2
			if BLADES:
				clumps = 0        # the blade carpet (_blade_patches) is the grass now
			# Roadside grass clumps: short at the tarmac, taller out to the boundary (not in towns or on
			# moorland). They take the place of the tall verge cards (k 2..4 below).
			var verge_here := use_verge and not town and not moor
			if verge_here:
				for q in VERGE_PER_STEP:
					var t := pow(rng.randf(), 1.1)            # a few more close to the road, where they are small
					var uv := hw + 0.15 + t * VERGE_REACH
					var hgt := lerpf(VERGE_H_MIN, VERGE_H_MAX, pow(t, 0.9)) * rng.randf_range(0.85, 1.15)
					var pv: Vector3 = base + right * (uv * side) + flat * rng.randf_range(-step * 0.5, step * 0.5)
					if paved and uv < hw + 2.15 + hgt * 0.8:
						continue
					if not arms.is_empty() and world.on_arms(arms, pv.x, pv.z):
						continue
					if world.on_road(pv.x, pv.z, 0.1 + hgt * 0.75) or world.on_turnaround(pv.x, pv.z) or not _box_clear(pv.x, pv.z, false) or world.on_island(pv.x, pv.z):
						continue
					pv.y = _box_y(pv.x, pv.z, world.height_at(pv.x, pv.z) - 0.02)
					if is_nan(pv.y):
						continue
					if absf(pv.y - base.y) > 6.0:
						continue
					var vc := Color(rng.randf_range(0.86, 1.0), rng.randf_range(0.9, 1.0), rng.randf_range(0.8, 0.95))
					_push(verge, pv, rng.randf() * TAU, Vector3(hgt * 1.25, hgt, hgt * 1.25), vc)
			# A town grass verge between kerb and footway (plan._verges): a blanket of short, mown
			# 3D grass clumps on it, so it isn't a flat painted strip.
			var tv := world.verge_at(d, side) if town else 0.0
			if use_verge and tv > 0.3 and world.pavement_at(d, side):
				for q in TOWN_VERGE_PER_STEP:
					var uv2 := hw + 0.2 + rng.randf() * (tv - 0.25)
					var hg := rng.randf_range(0.07, 0.17)
					var pt: Vector3 = base + right * (uv2 * side) + flat * rng.randf_range(-step * 0.5, step * 0.5)
					if world.in_box(pt.x, pt.z, 0.3) or (not arms.is_empty() and world.on_arms(arms, pt.x, pt.z)):
						continue
					pt.y = base.y + WorldData.KERB_H + 0.01
					var tc := Color(rng.randf_range(0.9, 1.0), rng.randf_range(0.92, 1.0), rng.randf_range(0.82, 0.95))
					_push(verge, pt, rng.randf() * TAU, Vector3(hg * 1.6, hg, hg * 1.6), tc)
			for k in clumps:
				if verge_here and k >= 2 and k < 5:
					continue   # the model clumps cover the verge out to the boundary
				var u: float
				var sc: float
				if town:
					u = hw + 1.25 + rng.randf() * 0.8
					sc = rng.randf_range(0.3, 0.5)
				elif moor:
					u = hw + 1.25 + pow(rng.randf(), 1.6) * 10.0
					sc = rng.randf_range(0.4, 0.8)
				elif k < 2:
					# UK verge: a short, mown-looking strip next to the tarmac...
					u = hw + 0.3 + rng.randf() * 1.0
					sc = rng.randf_range(0.22, 0.38)
				elif k < 5:
					# ...then thick long grass right up to the hedge or wall (~2.4 m out)...
					u = hw + 1.2 + rng.randf() * 1.3
					sc = rng.randf_range(0.7, 1.15)
				else:
					# ...and meadow grass on in the field behind it (a blanket, out to FIELD_REACH).
					u = hw + 3.4 + pow(rng.randf(), 1.15) * FIELD_REACH
					sc = rng.randf_range(0.3, 0.6)
				var along := rng.randf_range(-step * 0.5, step * 0.5)
				var p: Vector3 = base + right * (u * side) + flat * along
				if paved and u < hw + 2.15 + sc * 0.5:
					continue
				if not arms.is_empty() and world.on_arms(arms, p.x, p.z):
					continue   # never on a side road or track (or its mouth)
				# Never on tarmac: not this stretch's, and not another stretch of the road that this
				# point happens to land on (the inside of a hairpin, a turning loop). The margin
				# grows with the clump so its blades don't hang over the edge either.
				if world.on_road(p.x, p.z, 0.15 + sc * 0.45) or world.on_turnaround(p.x, p.z) or not _box_clear(p.x, p.z, town) or world.on_island(p.x, p.z):
					continue
				p.y = _box_y(p.x, p.z, world.height_at(p.x, p.z))
				if is_nan(p.y):
					continue
				if absf(p.y - base.y) > 6.0:
					continue
				var yaw := rng.randf() * TAU
				if use_verge:
					# 3D grass everywhere (owner, 15 Nov 2026: "i want 3d grass everywhere, dont like
					# tufts"): the roadside clump model instead of crossed cards, tinted per clump.
					var tc2 := Color(rng.randf_range(0.86, 1.0), rng.randf_range(0.92, 1.02), rng.randf_range(0.8, 0.95))
					if rng.randf() < 0.18:
						tc2 = Color(tc2.r * 1.1, tc2.g * 1.04, tc2.b * 0.85)   # fresher yellow-green
					if moor:
						tc2 = Color(1.25, 1.02, 0.55)                          # wiry, straw-coloured moor grass
						sc *= 0.75
					_push(verge, p, yaw, Vector3(sc * 1.25, sc, sc * 1.25), tc2)
					continue
				# Lush, varied greens: mostly deep green, some fresher yellow-green tufts.
				var gc := Color(rng.randf_range(0.72, 0.95), rng.randf_range(1.0, 1.22), rng.randf_range(0.62, 0.85))
				if rng.randf() < 0.18:
					gc = Color(gc.r * 1.18, gc.g * 1.05, gc.b * 0.8)
				if moor:
					gc = Color(gc.r * 1.7, gc.g * 0.88, gc.b * 0.35)  # wiry, straw-coloured moor grass
					sc *= 0.75
				_push(grass, p, yaw, Vector3(sc * 1.6, sc, sc * 1.6), gc)
			if not plant_mmis.is_empty() and rng.randf() < 0.07 * density * plant_rate:
				var u2 := hw + 1.6 + rng.randf() * 6.0
				var p2: Vector3 = base + right * (u2 * side)
				p2.y = _box_y(p2.x, p2.z, world.height_at(p2.x, p2.z) - 0.05)
				var kind := rng.randi() % plant_mmis.size()
				var sc2 := rng.randf_range(0.5, 1.1)
				# Flowering plants (clover, ragwort) die back from late autumn to early spring.
				var se := season
				var in_season: bool = not plant_flowers[kind] or (se <= 2.55 and se >= 0.25)
				if in_season and (arms.is_empty() or not world.on_arms(arms, p2.x, p2.z)) and not world.on_road(p2.x, p2.z, 0.8) 						and not (paved and u2 < hw + 2.7) \
						and not world.on_turnaround(p2.x, p2.z, 1.0) and not is_nan(p2.y) and _box_clear(p2.x, p2.z, town) \
						and not world.in_water(p2.x, p2.z):       # (V-014: none in a stream by the road)
					_push(plants[kind], p2, rng.randf() * TAU, Vector3.ONE * sc2, Color.WHITE, false)
		d += step
	return {"grass": grass, "verge": verge, "plants": plants}

static func _push(buf: PackedFloat32Array, p: Vector3, yaw: float, sc: Vector3, col: Color, with_color := true) -> void:
	var c := cos(yaw)
	var s := sin(yaw)
	buf.append_array([c * sc.x, 0.0, s * sc.z, p.x, 0.0, sc.y, 0.0, p.y, -s * sc.x, 0.0, c * sc.z, p.z])
	if with_color:
		buf.append_array([col.r, col.g, col.b, 1.0])

func _grass_mesh(tex: SharedTextures) -> ArrayMesh:
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	for b in 130:
		var x0 := rng.randf_range(12, 244)
		var h := rng.randf_range(80, 252)
		var lean := rng.randf_range(-45, 45)
		var w := rng.randf_range(2.5, 5.5)
		var shade := rng.randf_range(0.55, 1.0)
		var col := Color(0.62 * shade, shade, 0.42 * shade)
		for yy in int(h):
			var t := yy / h
			var cx := x0 + lean * t * t
			var half := w * (1.0 - t)
			for xx in range(int(cx - half), int(cx + half) + 1):
				if xx >= 0 and xx < 256:
					var c := col
					c.v *= 0.65 + 0.35 * t
					img.set_pixel(xx, 255 - yy, c)
	img.generate_mipmaps()
	var mat := ShaderMaterial.new()
	mat.shader = FOLIAGE
	mat.set_shader_parameter("leaf_tex", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("base_color", tex.grass_colour())
	mat.set_shader_parameter("wind_strength", 3.0)
	mat.set_shader_parameter("translucency", 0.35)
	mat.set_shader_parameter("fade_distance", 95.0)
	mat.set_shader_parameter("up_normals", true)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 3:
		var a := PI * k / 3.0
		var dx := Vector3(cos(a), 0, sin(a)) * 0.5
		var q := [[-dx, Vector2(0, 1)], [dx, Vector2(1, 1)], [dx + Vector3.UP, Vector2(1, 0)],
			[-dx, Vector2(0, 1)], [dx + Vector3.UP, Vector2(1, 0)], [-dx + Vector3.UP, Vector2(0, 0)]]
		for v in q:
			st.set_normal(Vector3.UP)
			st.set_uv(v[1])
			st.add_vertex(v[0])
	var mesh := st.commit()
	mesh.surface_set_material(0, mat)
	return mesh
