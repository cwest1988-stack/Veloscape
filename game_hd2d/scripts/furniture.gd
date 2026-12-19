extends Node3D
## Street furniture from the builder's furniture.json (builder/veloscape_builder/furniture.py):
## telegraph poles with sagging wires (some spans crossing over the road), speed-limit,
## national-speed-limit and village name signs at town edges, and fingerposts at junctions.
## Items are set on the terrain here, using the detailed tile heights.

var _face_mats := {}
var _w: WorldData = null     # the world being built (journey sections: what it owns, _add_instances)
const HdWallsS := preload("res://scripts/hd_walls.gd")

func build(world: WorldData, lib: MeshLib, tex: SharedTextures) -> void:
	for c in get_children():
		c.queue_free()
	_w = world
	_face_mats.clear()
	_lamps.clear()
	_lamp_mats.clear()
	_build_bridges(world, lib)
	_build_arm_bridges(world, lib)
	_build_street_lights(world, lib, tex)
	_build_village_churches(world, lib)
	_build_farmland_props(world, lib)
	_build_moor_bothies(world, lib)
	_build_farmsteads(world, lib)
	var path := world.dir.path_join("furniture.json")
	if not FileAccess.file_exists(path):
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		return
	var wood: Material = lib._props(6, Color(0.40, 0.31, 0.22), tex)
	var metal: Material = lib._props(0, Color(0.55, 0.56, 0.57), tex)
	var white: Material = lib._props(0, Color(0.93, 0.93, 0.91), tex)
	var black: Material = lib._props(0, Color(0.05, 0.05, 0.05), tex)
	var wire: Material = lib._props(0, Color(0.03, 0.03, 0.03), tex)
	_build_poles(world, data.get("poles", []), wood, black, wire, lib)
	for s in data.get("signs", []):
		if world.owns_xz(float(s["x"]), float(s["z"])):
			if str(s["type"]) in ["speed", "nsl"] and world.single_track_xz(float(s["x"]), float(s["z"])):
				continue    # no speed-limit signs on a path / single-track lane (owner, 10 Dec 2026)
			_build_sign(world, s, metal, white, black, lib, tex)
	_build_props(world, data.get("props", []), lib)
	_build_grids(world, data.get("grids", []), lib, tex, metal, black)

# --------------------------------------------- roadside plan furniture (builder plan.py)
## Post boxes, grit bins and snow poles: one MeshLib mesh each, local +Z towards the road.
func _build_props(world: WorldData, props: Array, lib: MeshLib) -> void:
	var by_type := {}
	for pr in props:
		var t := str(pr["type"])
		if not lib.near.has(t):
			continue
		var x: float = pr["x"]
		var z: float = pr["z"]
		var f := Vector3(float(pr["fx"]), 0, float(pr["fz"])).normalized()
		var xf := Transform3D(Basis(Vector3(f.z, 0, -f.x), Vector3.UP, f), Vector3(x, _ground(world, x, z) - 0.03, z))
		if not by_type.has(t):
			by_type[t] = []
		by_type[t].append(xf)
	for t in by_type:
		_add_instances(lib.near[t], by_type[t])

## Cattle grids where the road meets open moor: steel bars across the carriageway over a dark pit,
## low stone wing walls at both edges, and a bypass field gate across the verge on one side.
func _build_grids(world: WorldData, grids: Array, lib: MeshLib, tex: SharedTextures, metal: Material, black: Material) -> void:
	if grids.is_empty():
		return
	var steel: Material = lib._props(0, Color(0.42, 0.43, 0.44), tex)
	for g in grids:
		if not world.owns_s(float(g["s"])):
			continue
		var pose := world.pose_at(float(g["s"]))
		var c: Vector3 = pose["pos"]
		var fwd: Vector3 = pose["flat_forward"]
		var right := fwd.cross(Vector3.UP).normalized()
		var hw: float = float(g["hw"])
		var half := hw + 0.35
		const LEN := 2.6
		# Follow the road's gradient: heights at both ends of the grid.
		var s0 := float(g["s"])
		var y0: float = (world.pose_at(s0 - LEN * 0.5)["pos"] as Vector3).y
		var y1: float = (world.pose_at(s0 + LEN * 0.5)["pos"] as Vector3).y
		var up := Vector3(0, y1 - y0, 0) / LEN
		var pit := SurfaceTool.new()
		pit.begin(Mesh.PRIMITIVE_TRIANGLES)
		var e := Vector3(0, 0.015, 0)
		var lo := Vector3(c.x, y0, c.z) - fwd * LEN * 0.5 + e
		var hi := Vector3(c.x, y1, c.z) + fwd * LEN * 0.5 + e
		MeshLib._quad(pit, lo - right * half, hi - right * half, hi + right * half, lo + right * half, Vector3.UP)
		_add_mesh(pit, black, null, false)
		var bars := SurfaceTool.new()
		bars.begin(Mesh.PRIMITIVE_TRIANGLES)
		for k in 13:
			var along := -LEN * 0.5 + 0.1 + k * (LEN - 0.2) / 12.0
			var bc := Vector3(c.x, (y0 + y1) * 0.5, c.z) + fwd * along + up * along + Vector3(0, 0.045, 0)
			_obox(bars, bc, right * half, Vector3(0, 0.025, 0), fwd * 0.04)
		_add_mesh(bars, steel)
		var walls := SurfaceTool.new()
		walls.begin(Mesh.PRIMITIVE_TRIANGLES)
		for sd in [-1.0, 1.0]:
			var wc: Vector3 = Vector3(c.x, (y0 + y1) * 0.5, c.z) + right * float(sd) * (half + 0.25) + Vector3(0, 0.3, 0)
			_obox(walls, wc, right * 0.25, Vector3(0, 0.42, 0), fwd * (LEN * 0.5 + 0.4) + up * (LEN * 0.5 + 0.4))
		var smat: Material = lib.materials["wall"]
		if world.regions != null:
			# British regions (V-011): the wing walls in the local stone (hd_walls.gd)
			var rm: Material = HdWallsS.proj_for(world, c.x, c.z)
			if rm != null:
				smat = rm
		var stone: ShaderMaterial = (smat as ShaderMaterial).duplicate()
		stone.set_shader_parameter("base_color", STONE_COL)
		_add_mesh(walls, stone)
		# Bypass gate across the verge beside the grid, in line with its middle.
		var gs := float(g["gate_side"])
		var hinge := c + right * gs * (half + 0.55)
		var span := 2.6
		var gx := right * gs * span
		var gate_xf := Transform3D(Basis(gx, Vector3.UP * 1.12, fwd), Vector3(hinge.x, _ground(world, hinge.x, hinge.z) - 0.02, hinge.z))
		_add_instances(lib.near["field_gate"], [gate_xf], Color(0.50, 0.40, 0.29), false)
		var posts: Array = []
		for q in [hinge - right * gs * 0.12, hinge + gx + right * gs * 0.12]:
			posts.append(Transform3D(Basis(Vector3.RIGHT * 0.2, Vector3.UP * 1.45, Vector3.BACK * 0.2), Vector3(q.x, _ground(world, q.x, q.z) - 0.15, q.z)))
		_add_instances(lib.near["gatepost_wood"], posts, Color(0.45, 0.36, 0.27), false)

func _ground(world: WorldData, x: float, z: float) -> float:
	var ij := Vector2i(int(floor(x / world.tile_size)), int(floor(z / world.tile_size)))
	if world.tile_exists(ij):
		world.load_tile_heights(ij)
	return world.height_at(x, z)

func _face(world: WorldData, rel: String, lib: MeshLib, tex: SharedTextures) -> Material:
	if _face_mats.has(rel):
		return _face_mats[rel]
	var img := Image.load_from_file(world.dir.path_join(rel))
	var m: Material = lib._props(9, Color(1, 1, 1), tex)
	if img != null and not img.is_empty():
		img.generate_mipmaps()
		(m as ShaderMaterial).set_shader_parameter("detail_tex", ImageTexture.create_from_image(img))
	_face_mats[rel] = m
	return m

# ------------------------------------------------------------------ poles and wires
const POLE_THIN := 0.55   # the pole model's width and depth relative to its height scale
var _moved_poles := 0

func _build_poles(world: WorldData, lines: Array, wood: Material, black: Material, wire_mat: Material, lib: MeshLib) -> void:
	var pole_st := SurfaceTool.new()
	pole_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cap_st := SurfaceTool.new()
	cap_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wire_st := SurfaceTool.new()
	wire_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var model: Mesh = lib.near.get("telegraph_pole")
	var xforms: Array = []
	var n_poles := 0
	for line in lines:
		var tops: Array = []
		var own_tops: Array = []
		for k in line.size():
			var q: Array = line[k]
			# Not in a drive (owner, 16 Nov 2026: pavements' "relationship with other elements"): a pole
			# standing where the kerb is dropped for a drive or a crossing moves along the road to the
			# end of it.
			var ni := world.nearest_sample(float(q[0]), float(q[1]))
			if ni >= 0 and ni < world.route_n - 1:
				var rb := ni * WorldData.ROUTE_STRIDE
				var rn := (ni + 1) * WorldData.ROUTE_STRIDE
				var tg := Vector2(world.route[rn] - world.route[rb], world.route[rn + 2] - world.route[rb + 2]).normalized()
				var off := Vector2(float(q[0]) - world.route[rb], float(q[1]) - world.route[rb + 2])
				var sd := 1.0 if (-tg.y * off.x + tg.x * off.y) > 0.0 else -1.0
				var esc := world.drop_escape(world.route[rb + 7] + off.dot(tg), sd, 0.4)
				if esc != 0.0:
					q = [float(q[0]) + tg.x * esc, float(q[1]) + tg.y * esc, q[2]]
					line[k] = q
					_moved_poles += 1
			var base := Vector3(float(q[0]), 0, float(q[1]))
			base.y = _ground(world, base.x, base.z) - 0.3
			var h: float = q[2]
			var own_p := world.owns_xz(base.x, base.z)
			own_tops.append(own_p)
			if not own_p:
				pass         # (a journey section: the next / previous section's pole)
			elif model != null:
				# The custom pole, its crossarm square to the wires.
				var qa: Array = line[maxi(k - 1, 0)]
				var qb: Array = line[mini(k + 1, line.size() - 1)]
				var along := Vector3(float(qb[0]) - float(qa[0]), 0, float(qb[1]) - float(qa[1]))
				along = along.normalized() if along.length() > 0.01 else Vector3.FORWARD
				var across := Vector3.UP.cross(along).normalized()
				# Slimmer than the model's proportions (owner, 14 Nov 2026: "narrower"): ~20 cm across.
				var b := Basis(across, Vector3.UP, across.cross(Vector3.UP))
				xforms.append(Transform3D(b * Basis.from_scale(Vector3(h * POLE_THIN, h, h * POLE_THIN)), base))
			else:
				MeshLib._cylinder(pole_st, base, base + Vector3(0, h, 0), 0.1, 0.075, 7, true)
				# Distribution box and wire brackets near the top.
				MeshLib._box(cap_st, base + Vector3(-0.11, h - 0.75, -0.11), base + Vector3(0.11, h - 0.45, 0.11))
			tops.append(base + Vector3(0, h - 0.3, 0))
			n_poles += 1
		for k in range(tops.size() - 1):
			if own_tops[k]:
				_span(wire_st, tops[k], tops[k + 1])
	if model != null:
		_add_instances(model, xforms)
	else:
		_add_mesh(pole_st, wood)
		_add_mesh(cap_st, black)
	_add_mesh(wire_st, wire_mat)

## Bound each instance batch spatially so camera and shadow passes can
## cull distant fields independently. The parent still controls seasonal visibility.
const INSTANCE_CELL := 128.0
func _add_instances(mesh: Mesh, xforms: Array, col := Color(-1, 0, 0), by_place := true) -> Node3D:
	if by_place and _w != null and not _w.j_owner.is_empty():
		# a journey section: only what stands on its own tiles (by_place false: the caller chose by route distance)
		xforms = xforms.filter(func(t): return _w.owns_xz((t as Transform3D).origin.x, (t as Transform3D).origin.z))
	if xforms.is_empty():
		return null
	if xforms.size() <= 1:
		return _instance_batch(self, mesh, xforms, col)
	var cells := {}
	for xf: Transform3D in xforms:
		var key := Vector2i(floori(xf.origin.x / INSTANCE_CELL), floori(xf.origin.z / INSTANCE_CELL))
		if not cells.has(key):
			cells[key] = []
		cells[key].append(xf)
	if cells.size() == 1:
		return _instance_batch(self, mesh, xforms, col)
	var group := Node3D.new()
	add_child(group)
	for batch in cells.values():
		_instance_batch(group, mesh, batch, col)
	return group

func _instance_batch(parent: Node3D, mesh: Mesh, xforms: Array, col: Color) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = col.r >= 0.0
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		if mm.use_colors:
			mm.set_instance_color(i, col)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	parent.add_child(mmi)
	return mmi

## Something that is only out in the fields part of the year (bales): main.gd _season_world shows / hides the group
## "hd_seasonal" by its "season_window" (from, to in season units; 0 = 1 March; may run past 4 into the next year).
func _seasonal(mmi: Node3D, from: float, to: float) -> void:
	if mmi == null:
		return
	mmi.add_to_group("hd_seasonal")
	mmi.set_meta("season_window", Vector2(from, to))
	var s := fposmod(SkyEnv.season, 4.0)
	var a := fposmod(from, 4.0)
	var b := fposmod(to, 4.0)
	mmi.visible = (s >= a and s < b) if a <= b else (s >= a or s < b)

## Two telephone wires between pole tops, sagging in the middle.
func _span(st: SurfaceTool, a: Vector3, b: Vector3) -> void:
	var dir := b - a
	var span := Vector2(dir.x, dir.z).length()
	if span < 1.0:
		return
	var side := Vector3(-dir.z, 0, dir.x).normalized()
	var sag := 0.25 + 0.012 * span
	const SEG := 12
	for wv in [-0.14, 0.14]:
		var w: float = wv
		var prev := Vector3.ZERO
		for k in SEG + 1:
			var t := float(k) / SEG
			var p: Vector3 = a.lerp(b, t) + side * w - Vector3(0, sag * 4.0 * t * (1.0 - t), 0)
			if k > 0:
				_ribbon(st, prev, p, 0.016)
			prev = p
	return

## Thin two-sided cross of quads along a wire segment (visible from every angle).
static func _ribbon(st: SurfaceTool, a: Vector3, b: Vector3, w: float) -> void:
	var d := (b - a).normalized()
	var s1 := d.cross(Vector3.UP).normalized() * (w * 0.5)
	var s2 := d.cross(s1).normalized() * (w * 0.5)
	for s in [s1, s2]:
		var n: Vector3 = d.cross(s).normalized()
		MeshLib._quad(st, a - s, b - s, b + s, a + s, n)
		MeshLib._quad(st, a + s, b + s, b - s, a - s, -n)

# ------------------------------------------------------------------------- street lights
const LIGHT_GAP := 33.0   # m between street lights along a town road

## Street lights through towns: grey columns ~6 m tall on the pavement by the kerb, with an
## outreach bracket and lantern over the road, staggered from side to side (only where there's a
## pavement, so never in a junction mouth or on a bridge).
func _build_street_lights(world: WorldData, lib: MeshLib, tex: SharedTextures) -> void:
	if world.zones_left.is_empty() and world.zones_right.is_empty():
		return
	var grey: Material = lib._props(0, Color(0.36, 0.37, 0.38), tex)
	var lens: Material = lib._props(0, Color(0.93, 0.90, 0.80), tex)
	# Street-light models (assets/models/street_light, tools/blender/street_lights.py): one style per
	# built-up stretch, each model at its own real height with its arm turned to reach over the road.
	var models: Array = lib.street_lights
	var model: Mesh = null if not models.is_empty() else lib.near.get("street_light")
	var arm: Vector3 = lib.prop_top.get("street_light", Vector3.RIGHT)
	arm = arm.normalized() if arm.length() > 0.02 else Vector3.RIGHT
	var arm_basis := Basis(arm, Vector3.UP, arm.cross(Vector3.UP))
	var xforms: Array = []
	var stretches := _light_stretches(world) if not models.is_empty() else []
	var styles := _light_styles(world, stretches, models)
	var chunks := {}   # "variant:chunk" -> Array[Transform3D]
	var used := {}
	var si := 0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sl := SurfaceTool.new()
	sl.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	var s := 10.0
	var k := 0
	var lamp_spots: Array = []   # [lamp position, towards the road, style]
	while s < world.length - 5.0:
		var side := -1.0 if k % 2 == 0 else 1.0
		if not world.pavement_at(s, side):
			side = -side
			if not world.pavement_at(s, side):
				s += 6.0   # not in town here: look again a little further on
				continue
		# not in the mouth of a drive or on a crossing's dropped kerb: the next clear spot along
		var esc := world.drop_escape(s, side, 0.5, true)
		if esc > 0.0:
			s += esc + 0.05
			continue
		var pose := world.pose_at(s)
		var flat: Vector3 = pose["flat_forward"]
		var right := flat.cross(Vector3.UP) * side
		var hw: float = pose["half_width"]
		var c: Vector3 = pose["pos"]
		var base := c + right * (hw + 0.5) + Vector3(0, WorldData.KERB_H, 0)
		if world.in_box(base.x, base.z, 1.0):
			s += 6.0      # not inside a junction box: try just past it
			continue
		if not world.owns_s(s):       # (a journey section: the next / previous section's stretch)
			k += 1
			s += LIGHT_GAP
			continue
		if not models.is_empty():
			while si < stretches.size() - 1 and s > float(stretches[si][1]) + 30.0:
				si += 1
			var vi: int = styles[si] if si < styles.size() else 0
			var lm: Dictionary = models[vi]
			var la: Vector3 = lm["arm"]
			la = la.normalized() if la.length() > 0.02 else Vector3.RIGHT
			var toward_road := -right
			var lb := Basis(toward_road, Vector3.UP, toward_road.cross(Vector3.UP)) \
				* Basis(la, Vector3.UP, la.cross(Vector3.UP)).inverse()
			var key := "%d:%d" % [vi, int(s / LIGHT_CHUNK)]
			if not chunks.has(key):
				chunks[key] = []
			chunks[key].append(Transform3D(lb.scaled(Vector3.ONE * float(lm["height"])), base - Vector3(0, 0.05, 0)))
			var sty := str(lm["style"])
			var lamp_at: Vector3 = base + toward_road * float(lm.get("reach", 1.2)) \
				+ Vector3(0, float(lm["height"]) - float(LAMP_DROP.get(sty, 0.25)), 0)
			lamp_spots.append([lamp_at, toward_road, sty])
			used[lm["name"]] = int(used.get(lm["name"], 0)) + 1
			count += 1
			k += 1
			s += LIGHT_GAP
			continue
		if model != null:
			var toward := -right
			var b := Basis(toward, Vector3.UP, toward.cross(Vector3.UP)) * arm_basis.inverse()
			xforms.append(Transform3D(b.scaled(Vector3.ONE * 6.5), base - Vector3(0, 0.05, 0)))
			count += 1
			k += 1
			s += LIGHT_GAP
			continue
		var top := base + Vector3(0, 6.0, 0)
		MeshLib._cylinder(st, base - Vector3(0, 0.3, 0), top, 0.085, 0.055, 8, true)
		# Outreach bracket over the road, rising slightly, then the lantern.
		var reach := -right * 1.1
		var tip := top + reach + Vector3(0, 0.12, 0)
		MeshLib._cylinder(st, top - Vector3(0, 0.05, 0), tip, 0.04, 0.035, 6, true)
		var lc := tip + (-right) * 0.28 + Vector3(0, -0.05, 0)
		_obox(st, lc + Vector3(0, 0.03, 0), -right * 0.34, Vector3(0, 0.06, 0), flat * 0.13)
		_obox(sl, lc - Vector3(0, 0.06, 0), -right * 0.3, Vector3(0, 0.03, 0), flat * 0.11)
		count += 1
		k += 1
		s += LIGHT_GAP
	if not models.is_empty():
		for key in chunks:
			var lm: Dictionary = models[int(str(key).get_slice(":", 0))]
			_add_light_chunk(lm["near"], chunks[key], 0.0, LIGHT_NEAR, true)
			_add_light_chunk(lm["far"], chunks[key], LIGHT_NEAR, LIGHT_FAR, false)
		var where: Array = []
		for i in stretches.size():
			where.append("km %.2f-%.2f %s" % [float(stretches[i][0]) / 1000.0, float(stretches[i][1]) / 1000.0,
				str(models[styles[i]]["style"])])
		print("Street lights: %d in %d built-up stretches %s: %s" % [count, stretches.size(), str(used), ", ".join(where)])
		_build_lamps(lamp_spots)
	elif model != null:
		_add_instances(model, xforms, Color(-1, 0, 0), false)
	elif count > 0:
		_add_mesh(st, grey)
		_add_mesh(sl, lens, null, false)

## Night lighting (owner, 17 Nov 2026: "enable a night mode with light etc."): every street light gets
## a real spot light under its lantern (no shadows, faded out beyond LAMP_FADE) and a glowing lantern
## (an emissive pad that blooms), both switched by set_night (sky_env's night_changed). Colours by
## style: LED 4000 K white, the 1960s-70s concrete columns low-pressure sodium orange, the main-road
## steel ones high-pressure sodium, the heritage lanterns warm white.
const LAMP_DROP := {"led": 0.12, "concrete": 0.45, "steel": 0.3, "heritage": 0.55}
const LAMP_COLOUR := {"led": Color(1.0, 0.94, 0.86), "concrete": Color(1.0, 0.58, 0.22),
	"steel": Color(1.0, 0.74, 0.44), "heritage": Color(1.0, 0.82, 0.62)}
const LAMP_ENERGY := 22.0
const LAMP_RANGE := 24.0
const LAMP_FADE := 140.0
var _lamps: Array = []       # SpotLight3D
var _lamp_mats: Array = []   # StandardMaterial3D of the glowing lanterns
var _night := 0.0
var _lamps_on := false

func _build_lamps(spots: Array) -> void:
	if spots.is_empty():
		return
	var by_style := {}
	for sp in spots:
		var sty: String = sp[2]
		if not by_style.has(sty):
			by_style[sty] = []
		by_style[sty].append(sp)
	var holder := Node3D.new()
	holder.name = "street_lamps"
	add_child(holder)
	var pad := SphereMesh.new()     # the lit lens under the lantern, flattened
	pad.radius = 0.2
	pad.height = 0.07
	pad.radial_segments = 12
	pad.rings = 4
	for sty in by_style:
		var col: Color = LAMP_COLOUR.get(sty, Color(1, 0.9, 0.8))
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = col
		mat.emission_enabled = true
		mat.emission = col
		mat.emission_energy_multiplier = 0.0
		_lamp_mats.append(mat)
		var list: Array = by_style[sty]
		for sp0 in list:
			var g := MeshInstance3D.new()
			g.mesh = pad
			g.material_override = mat
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			g.visibility_range_end = 1500.0
			holder.add_child(g)
			g.position = (sp0[0] as Vector3) - Vector3(0, 0.16, 0)    # (holder and furniture sit at the world's origin)
		for sp in list:
			var l := SpotLight3D.new()
			l.light_color = col
			l.light_energy = 0.0
			l.spot_range = LAMP_RANGE
			l.spot_angle = 68.0
			l.spot_angle_attenuation = 0.8
			l.spot_attenuation = 1.2
			l.light_specular = 0.4
			l.shadow_enabled = false
			l.distance_fade_enabled = true
			l.distance_fade_begin = LAMP_FADE
			l.distance_fade_length = 40.0
			l.visible = false
			holder.add_child(l)
			# pointing down, tipped a little out over the road
			var down := (Vector3.DOWN + (sp[1] as Vector3) * 0.5).normalized()
			l.transform = Transform3D(Basis.looking_at(down, sp[1] as Vector3), sp[0] as Vector3)
			_lamps.append(l)
	set_night(_night)

## 0 day .. 1 night: street lamps on as it gets dark (the lights come on in the dusk, the lanterns
## glow brighter as the sky darkens).
func set_night(k: float) -> void:
	_night = k
	var on := k > 0.15
	if not _lamps.is_empty() and on != _lamps_on:
		_lamps_on = on
		print("Street lamps %s: %d lights (night %.2f)" % ["on" if on else "off", _lamps.size(), k])
	for l in _lamps:
		(l as SpotLight3D).visible = on
		(l as SpotLight3D).light_energy = LAMP_ENERGY * clampf(k * 1.3, 0.0, 1.0)
	for m in _lamp_mats:
		(m as StandardMaterial3D).emission_energy_multiplier = 6.0 * clampf(k * 1.3, 0.0, 1.0) if on else 0.0

const LIGHT_CHUNK := 120.0   # m of route per street-light MultiMesh (visibility ranges work per chunk)
const LIGHT_NEAR := 150.0    # m: the detailed model within this, the far version beyond
const LIGHT_FAR := 1200.0
const VILLAGE_LEN := 450.0   # m: built-up stretches shorter than this are villages
## Style weights: villages get heritage lanterns and older columns, towns modern and main-road ones.
const LIGHT_STYLES := {"village": {"heritage": 0.6, "concrete": 0.2, "led": 0.2},
	"town": {"led": 0.45, "steel": 0.3, "concrete": 0.25}}

## Built-up stretches [s0, s1]: where there's a pavement on either side, gaps under 60 m (junction
## mouths, bridges) joined.
func _light_stretches(world: WorldData) -> Array:
	var out: Array = []
	var start := -1.0
	var last := -1.0e9
	var s := 0.0
	while s < world.length:
		if world.pavement_at(s, -1.0) or world.pavement_at(s, 1.0):
			if start < 0.0:
				start = s
			elif s - last > 60.0:
				out.append([start, last])
				start = s
			last = s
		s += 4.0
	if start >= 0.0:
		out.append([start, last])
	return out

## One model index per stretch, picked from its start distance (the same every ride), weighted by
## the stretch's kind; a loop's stretch across the lap line keeps one style.
func _light_styles(world: WorldData, stretches: Array, models: Array) -> Array:
	var out: Array = []
	for i in stretches.size():
		var s0: float = stretches[i][0]
		var s1: float = stretches[i][1]
		var weights: Dictionary = LIGHT_STYLES["village" if s1 - s0 < VILLAGE_LEN else "town"]
		var cand: Array = []
		var total := 0.0
		for vi in models.size():
			var w := float(weights.get(str(models[vi]["style"]), 0.0))
			if w > 0.0:
				cand.append([vi, w])
				total += w
		cand.sort_custom(func(a, b): return float(a[1]) > float(b[1]))   # most likely style first
		var h := fposmod(sin(s0 * 12.9898 + 78.233) * 43758.5453, 1.0)
		var pick := int(h * models.size()) % models.size()
		if total > 0.0:
			var acc := 0.0
			for c in cand:
				acc += float(c[1]) / total
				if h <= acc:
					pick = int(c[0])
					break
			if h > acc:
				pick = int(cand[-1][0])
		out.append(pick)
	if world.closed and stretches.size() > 1 and float(stretches[0][0]) < 60.0 \
			and float(stretches[-1][1]) > world.length - 60.0:
		out[-1] = out[0]
	return out

## One chunk of street lights at one level of detail.
func _add_light_chunk(mesh: Mesh, xforms: Array, begin: float, end: float, shadows: bool) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.visibility_range_begin = begin
	mi.visibility_range_begin_margin = 10.0 if begin > 0.0 else 0.0
	mi.visibility_range_end = end
	mi.visibility_range_end_margin = 10.0
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

## Box from its centre and three half-extent vectors.
static func _obox(st: SurfaceTool, c: Vector3, ax: Vector3, ay: Vector3, az: Vector3) -> void:
	for f in [[ax, 1], [ax, -1], [ay, 1], [ay, -1], [az, 1], [az, -1]]:
		var axis: Vector3 = f[0]
		var sg: int = f[1]
		var n := axis.normalized() * sg
		var u := ay if axis != ay else az
		var v := az if axis != az else ax
		var q := c + axis * sg
		MeshLib._quad(st, q - u - v, q + u - v, q + u + v, q - u + v, n)

# ------------------------------------------------------------------------- bridges
const STONE_COL := Color(0.47, 0.45, 0.40)   # the wall material's neutral colour (props kind 3)

## Stone arch bridges where rivers and wide streams pass under the road (world.json "bridges",
## from builder water.py). Each follows the road from s0 to s1: parapets both sides, the outer
## (spandrel) walls running down to the ground with the arch cut out of them, the arch's
## underside, and the abutments either side of the water.
func _build_bridges(world: WorldData, lib: MeshLib) -> void:
	if world.bridges.is_empty():
		return
	var mat: Material = lib.materials["wall"]
	for b in world.bridges:
		if not world.owns_s(float(b.get("s", 0.0))):
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_bridge_mesh(world, b, st)
		var bmat := mat
		if world.regions != null:
			# British regions (V-011): built of the stone of the village / region it stands in (hd_walls.gd)
			var bp: Vector3 = world.pose_at(float(b["s"]))["pos"]
			var rm: Material = HdWallsS.proj_for(world, bp.x, bp.z)
			if rm != null:
				bmat = rm
		_add_mesh(st, bmat)
	preload("res://scripts/hd_walls.gd").bridge_copings(world, self)   # HD-2D: the walls' coping stones on the parapets

## Side roads over water (builder junctions.bridge_arms; owner, 15 Nov 2026: "the road to the right
## now crosses water so should be a bridge"): along each span [w0, w1] of the arm, stone parapets on
## both edges (outside the verge skirt, which they hide), a deck edge down to a beam and the deck's
## underside, abutments at the banks and piers in the water about every 22 m.
const ARM_PARAPET_H := 1.0
const ARM_DECK_T := 1.2       # m from the road surface down to the bottom of the deck beam

func _build_arm_bridges(world: WorldData, lib: MeshLib) -> void:
	var cols := world.junction_cols
	var stv := world.junction_stride
	var V := world.junction_verts
	var mat: Material = lib.materials["wall"]
	for arm in world.junction_arms:
		if not arm.has("bridges") or not world.owns_s(float(arm.get("s", 0.0))):
			continue
		var rows := int(arm["rows"])
		var o := int(arm["offset"])
		if rows < 2 or (o + rows * cols) * stv > V.size():
			continue
		var at := func(r: int, c: int) -> Vector3:
			var b := (o + r * cols + c) * stv
			return Vector3(V[b], V[b + 1], V[b + 2])
		for br in arm["bridges"]:
			var w0 := float(br[0]) - 1.5
			var w1 := float(br[1]) + 1.5
			var wy := float(br[2])
			# rows on the span: their two carriageway edges and the way out across the road
			var L: Array = []
			var R: Array = []
			var W: Array = []
			for r in rows:
				var w := V[(o + r * cols) * stv + 4]
				if w < w0 or w > w1:
					continue
				L.append(at.call(r, 1))
				R.append(at.call(r, cols - 2))
				W.append(w)
			if L.size() < 2:
				continue
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for side in [0, 1]:
				var E: Array = L if side == 0 else R
				var Oth: Array = R if side == 0 else L
				for k in E.size() - 1:
					var a0: Vector3 = E[k]
					var a1: Vector3 = E[k + 1]
					var out0: Vector3 = (a0 - (Oth[k] as Vector3))
					out0.y = 0
					out0 = out0.normalized()
					var out1: Vector3 = (a1 - (Oth[k + 1] as Vector3))
					out1.y = 0
					out1 = out1.normalized()
					var i0 := a0 + out0 * 0.65
					var i1 := a1 + out1 * 0.65
					var x0 := a0 + out0 * 1.1
					var x1 := a1 + out1 * 1.1
					var up := Vector3(0, ARM_PARAPET_H, 0)
					var dn := Vector3(0, -ARM_DECK_T, 0)
					var along := (a1 - a0).normalized()
					var nout := along.cross(Vector3.UP).normalized()
					if nout.dot(out0) < 0.0:
						nout = -nout
					_bquad(st, i0, i1, i1 + up, i0 + up, -nout)                 # parapet, road side
					_bquad(st, i0 + up, i1 + up, x1 + up, x0 + up, Vector3.UP)  # coping
					_bquad(st, x0 + dn, x1 + dn, x1 + up, x0 + up, nout)        # outer face down to the beam
					_bquad(st, a0, a1, i1, i0, Vector3.UP)                      # strip between kerb and parapet
			# deck underside
			for k in L.size() - 1:
				var dn := Vector3(0, -ARM_DECK_T, 0)
				var l0: Vector3 = L[k]
				var l1: Vector3 = L[k + 1]
				var r0: Vector3 = R[k]
				var r1: Vector3 = R[k + 1]
				var e0 := (l0 - r0).normalized() * 1.1
				var e1 := (l1 - r1).normalized() * 1.1
				_bquad(st, l0 + e0 + dn, l1 + e1 + dn, r1 - e1 + dn, r0 - e0 + dn, Vector3.DOWN)
			# abutments at both ends and piers every ~22 m between
			var span := float(W[W.size() - 1]) - float(W[0])
			var npiers := int(floor(span / 22.0))
			var marks: Array = [0, W.size() - 1]
			for p in npiers:
				var target := float(W[0]) + span * float(p + 1) / float(npiers + 1)
				var best := 0
				for k in W.size():
					if absf(float(W[k]) - target) < absf(float(W[best]) - target):
						best = k
				marks.append(best)
			for m in marks:
				var l: Vector3 = L[m]
				var r: Vector3 = R[m]
				var k2 := mini(m + 1, L.size() - 1)
				var k1 := maxi(m - 1, 0)
				var along: Vector3 = ((L[k2] as Vector3) - (L[k1] as Vector3))
				along.y = 0
				along = along.normalized() * (0.6 if m != 0 and m != W.size() - 1 else 1.0)
				var top := minf(l.y, r.y) - ARM_DECK_T + 0.05
				var bot := wy - 3.0
				var c := (l + r) * 0.5
				var hx := (l - r).length() * 0.5 + 0.9
				var axis := (l - r).normalized()
				# a box from top to bot: across the road (axis) hx, along it `along`
				var p0 := Vector3(c.x, bot, c.z) - axis * hx - along
				var p1 := Vector3(c.x, bot, c.z) + axis * hx - along
				var p2 := Vector3(c.x, bot, c.z) + axis * hx + along
				var p3 := Vector3(c.x, bot, c.z) - axis * hx + along
				var h := Vector3(0, top - bot, 0)
				var fa := -along.normalized()
				_bquad(st, p0, p1, p1 + h, p0 + h, fa)
				_bquad(st, p2, p3, p3 + h, p2 + h, -fa)
				_bquad(st, p1, p2, p2 + h, p1 + h, axis)
				_bquad(st, p3, p0, p0 + h, p3 + h, -axis)
			var amat := mat
			if world.regions != null:
				# British regions (V-011): the span in the stone of the place it stands (its middle row)
				var am: Vector3 = ((L[L.size() / 2] as Vector3) + (R[R.size() / 2] as Vector3)) * 0.5
				var rm: Material = HdWallsS.proj_for(world, am.x, am.z)
				if rm != null:
					amat = rm
			_add_mesh(st, amat)

func _bridge_mesh(world: WorldData, b: Dictionary, st: SurfaceTool) -> void:
	var sc: float = b["s"]
	var s0: float = b["s0"]
	var s1: float = b["s1"]
	var a: float = b["a"]
	var spring: float = float(b["water_y"]) + 0.35
	var crown := maxf(float(b["road_y"]) - 0.65, spring + 0.6)
	var bed: float = float(b["bed_y"]) - 0.8
	const IN := 0.25       # parapet inner face, beyond the road's half width
	const OUT := 0.7       # parapet outer face / spandrel wall
	const TOP := 1.0       # parapet height above the road edge
	# Stations along the road: every 0.5 m, plus exactly at the arch springing points.
	var ss: Array = []
	var x := s0
	while x < s1:
		ss.append(x)
		x += 0.5
	ss.append(s1)
	for e in [sc - a, sc + a]:
		if e > s0 and e < s1:
			ss.append(e)
	ss.sort()
	var rows: Array = []   # per station: {x, c, r, f, hw, y, low[side]}
	for s: float in ss:
		var pose := world.pose_at(s)
		var flat: Vector3 = pose["flat_forward"]
		var r := flat.cross(Vector3.UP)
		var c: Vector3 = pose["pos"]
		var hw: float = pose["half_width"]
		var u := s - sc
		var low := {}
		for side: float in [-1.0, 1.0]:
			var q := c + r * side * (hw + OUT)
			var y: float
			if absf(u) < a - 0.01:
				y = spring + (crown - spring) * sqrt(maxf(1.0 - (u / a) * (u / a), 0.0))
			else:
				y = minf(_ground(world, q.x, q.z) - 0.6, c.y - 0.3)
			low[side] = y
		rows.append({"u": u, "c": c, "r": r, "f": flat, "hw": hw, "low": low})
	for k in rows.size() - 1:
		var A: Dictionary = rows[k]
		var B: Dictionary = rows[k + 1]
		var ca: Vector3 = A["c"]
		var cb: Vector3 = B["c"]
		var ra: Vector3 = A["r"]
		var rb: Vector3 = B["r"]
		var ha: float = A["hw"]
		var hb: float = B["hw"]
		for side: float in [-1.0, 1.0]:
			var nout := (ra + rb).normalized() * side
			# Parapet: inner face, coping, then the outer face down to the arch or the ground.
			var ia := ca + ra * side * (ha + IN)
			var ib := cb + rb * side * (hb + IN)
			var oa := ca + ra * side * (ha + OUT)
			var ob := cb + rb * side * (hb + OUT)
			var up := Vector3(0, TOP, 0)
			_bquad(st, ia + Vector3(0, -0.1, 0), ib + Vector3(0, -0.1, 0), ib + up, ia + up, -nout)
			_bquad(st, ia + up, ib + up, ob + up, oa + up, Vector3.UP)
			_bquad(st, Vector3(oa.x, A["low"][side], oa.z), Vector3(ob.x, B["low"][side], ob.z), ob + up, oa + up, nout)
		# Arch underside, across the full width.
		if absf(float(A["u"])) < a + 0.01 and absf(float(B["u"])) < a + 0.01 and (absf(float(A["u"])) < a - 0.01 or absf(float(B["u"])) < a - 0.01):
			var la := ca - ra * (ha + OUT)
			var lb := cb - rb * (hb + OUT)
			var qa := ca + ra * (ha + OUT)
			var qb := cb + rb * (hb + OUT)
			_bquad(st, Vector3(la.x, A["low"][-1.0], la.z), Vector3(lb.x, B["low"][-1.0], lb.z),
				Vector3(qb.x, B["low"][1.0], qb.z), Vector3(qa.x, A["low"][1.0], qa.z), Vector3.DOWN)
	# Abutments: the faces either side of the water, from the springing down into the bed.
	for row in rows:
		var u: float = row["u"]
		if absf(absf(u) - a) > 0.02:
			continue
		var c: Vector3 = row["c"]
		var r: Vector3 = row["r"]
		var hw: float = row["hw"]
		var n: Vector3 = (row["f"] as Vector3) * (-signf(u))
		var l := c - r * (hw + OUT)
		var q := c + r * (hw + OUT)
		_bquad(st, Vector3(l.x, bed, l.z), Vector3(q.x, bed, q.z), Vector3(q.x, spring, q.z), Vector3(l.x, spring, l.z), n)
	# Parapet ends.
	for k in [0, rows.size() - 1]:
		var row: Dictionary = rows[k]
		var c: Vector3 = row["c"]
		var r: Vector3 = row["r"]
		var hw: float = row["hw"]
		var n: Vector3 = (row["f"] as Vector3) * (-1.0 if k == 0 else 1.0)
		for side: float in [-1.0, 1.0]:
			var i := c + r * side * (hw + IN)
			var o := c + r * side * (hw + OUT)
			_bquad(st, i + Vector3(0, -0.1, 0), o + Vector3(0, float(row["low"][side]) - c.y, 0), o + Vector3(0, TOP, 0), i + Vector3(0, TOP, 0), n)

## Triangle with the wall material's neutral vertex colour (the shader tints relative to it).
static func _btri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		var t := b
		b = c
		c = t
	for p in [a, b, c]:
		st.set_color(STONE_COL)
		st.set_normal(n)
		st.add_vertex(p)

static func _bquad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
	_btri(st, a, b, c, n)
	_btri(st, a, c, d, n)

func _add_mesh(st: SurfaceTool, mat: Material, parent: Node3D = null, shadows := true) -> void:
	var mesh := st.commit()
	if mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(parent if parent else self).add_child(mi)

# ------------------------------------------------------------------------- signs
func _build_sign(world: WorldData, s: Dictionary, metal: Material, white: Material, black: Material, lib: MeshLib, tex: SharedTextures) -> void:
	var node := Node3D.new()
	add_child(node)
	var x: float = s["x"]
	var z: float = s["z"]
	node.position = Vector3(x, _ground(world, x, z) - 0.05, z)
	var f := Vector3(float(s["fx"]), 0, float(s["fz"])).normalized()
	# Local +Z faces the oncoming rider.
	node.basis = Basis(Vector3(f.z, 0, -f.x), Vector3.UP, f)
	match str(s["type"]):
		"speed", "nsl":
			var post := SurfaceTool.new()
			post.begin(Mesh.PRIMITIVE_TRIANGLES)
			MeshLib._cylinder(post, Vector3.ZERO, Vector3(0, 2.25, -0.02), 0.035, 0.035, 8, true)
			_disc(post, Vector3(0, 1.95, -0.005), 0.31, Vector3.BACK * -1.0, false)  # grey back
			_add_mesh(post, metal, node)
			var face := SurfaceTool.new()
			face.begin(Mesh.PRIMITIVE_TRIANGLES)
			_disc(face, Vector3(0, 1.95, 0.0), 0.3, Vector3.BACK, true)
			_add_mesh(face, _face(world, str(s["tex"]), lib, tex), node, false)
		"village":
			var posts := SurfaceTool.new()
			posts.begin(Mesh.PRIMITIVE_TRIANGLES)
			for px in [-0.55, 0.55]:
				MeshLib._cylinder(posts, Vector3(px, 0, -0.03), Vector3(px, 1.6, -0.03), 0.035, 0.035, 8, true)
			MeshLib._box(posts, Vector3(-0.72, 1.02, -0.025), Vector3(0.72, 1.58, -0.005))
			_add_mesh(posts, metal, node)
			var board := SurfaceTool.new()
			board.begin(Mesh.PRIMITIVE_TRIANGLES)
			MeshLib._tri(board, Vector3(-0.72, 1.02, 0), Vector3(0.72, 1.02, 0), Vector3(0.72, 1.58, 0), Vector3.BACK, Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
			MeshLib._tri(board, Vector3(-0.72, 1.02, 0), Vector3(0.72, 1.58, 0), Vector3(-0.72, 1.58, 0), Vector3.BACK, Vector2(0, 1), Vector2(1, 0), Vector2(0, 0))
			_add_mesh(board, _face(world, str(s["tex"]), lib, tex), node, false)
		"warn":
			# Warning triangle (cattle grid, sheep) on a grey post: the face texture's triangle corners
			# sit at (128, 10), (10, 214), (246, 214) of 256 px (builder SignFaces.warn).
			var post := SurfaceTool.new()
			post.begin(Mesh.PRIMITIVE_TRIANGLES)
			MeshLib._cylinder(post, Vector3.ZERO, Vector3(0, 2.2, -0.02), 0.035, 0.035, 8, true)
			_add_mesh(post, metal, node)
			var face := SurfaceTool.new()
			face.begin(Mesh.PRIMITIVE_TRIANGLES)
			var w := 0.75
			var top := Vector3(0, 1.55 + w * 0.866, 0)
			var bl := Vector3(-w * 0.5, 1.55, 0)
			var br := Vector3(w * 0.5, 1.55, 0)
			MeshLib._tri(face, bl, br, top, Vector3.BACK, Vector2(10.0 / 256, 214.0 / 256), Vector2(246.0 / 256, 214.0 / 256), Vector2(0.5, 10.0 / 256))
			_add_mesh(face, _face(world, str(s["tex"]), lib, tex), node, false)
			var back := SurfaceTool.new()
			back.begin(Mesh.PRIMITIVE_TRIANGLES)
			MeshLib._tri(back, bl - Vector3(0, 0, 0.01), br - Vector3(0, 0, 0.01), top - Vector3(0, 0, 0.01), Vector3.FORWARD)
			_add_mesh(back, metal, node)
		"footpath":
			# Wooden public-footpath fingerpost: the arm points along the path into the field.
			var wood: Material = lib.materials["wood"]
			var post := SurfaceTool.new()
			post.begin(Mesh.PRIMITIVE_TRIANGLES)
			MeshLib._box(post, Vector3(-0.06, 0, -0.06), Vector3(0.06, 1.9, 0.06))
			_add_mesh(post, wood, node)
			for fg in s.get("fingers", []):
				var g := Vector3(float(fg["dx"]), 0, float(fg["dz"])).normalized()
				var arm := Node3D.new()
				add_child(arm)
				arm.position = node.position + Vector3(0, 1.65, 0)
				arm.basis = Basis(g, Vector3.UP, Vector3(-g.z, 0, g.x))
				var m := _finger_mesh(0.9)
				m.surface_set_material(0, _face(world, str(s["tex"]), lib, tex))
				m.surface_set_material(1, wood)
				var mi := MeshInstance3D.new()
				mi.mesh = m
				arm.add_child(mi)
		"finger":
			var post := SurfaceTool.new()
			post.begin(Mesh.PRIMITIVE_TRIANGLES)
			MeshLib._cylinder(post, Vector3.ZERO, Vector3(0, 2.7, 0), 0.055, 0.05, 8, true)
			_add_mesh(post, white, node)
			var top := SurfaceTool.new()
			top.begin(Mesh.PRIMITIVE_TRIANGLES)
			MeshLib._cylinder(top, Vector3(0, 2.7, 0), Vector3(0, 2.86, 0), 0.07, 0.0, 8, false)
			MeshLib._cylinder(top, Vector3(0, 0, 0), Vector3(0, 0.35, 0), 0.065, 0.06, 8, false)
			_add_mesh(top, black, node)
			var k := 0
			for fg in s.get("fingers", []):
				var g := Vector3(float(fg["dx"]), 0, float(fg["dz"])).normalized()
				var arm := Node3D.new()
				add_child(arm)
				arm.position = node.position + Vector3(0, 2.38 - 0.27 * k, 0)
				arm.basis = Basis(g, Vector3.UP, Vector3(-g.z, 0, g.x))
				var m := _finger_mesh(float(fg["len"]))
				m.surface_set_material(0, _face(world, str(fg["tex"]), lib, tex))
				m.surface_set_material(1, white)
				var mi := MeshInstance3D.new()
				mi.mesh = m
				arm.add_child(mi)
				k += 1

## Flat round sign face in the local XY plane, facing `n` (+Z or -Z).
static func _disc(st: SurfaceTool, c: Vector3, r: float, n: Vector3, with_uv: bool) -> void:
	const SEG := 28
	for k in SEG:
		var a0 := TAU * k / SEG
		var a1 := TAU * (k + 1) / SEG
		var p0 := c + Vector3(cos(a0), sin(a0), 0) * r
		var p1 := c + Vector3(cos(a1), sin(a1), 0) * r
		var uc := Vector2(0.5, 0.5)
		var u0 := Vector2(0.5 + 0.5 * cos(a0), 0.5 - 0.5 * sin(a0)) if with_uv else uc
		var u1 := Vector2(0.5 + 0.5 * cos(a1), 0.5 - 0.5 * sin(a1)) if with_uv else uc
		MeshLib._tri(st, c, p0, p1, n, uc, u0, u1)

## Pointed fingerpost arm along local +X: surface 0 = both faces (text reads correctly from
## either side), surface 1 = the white edges.
static func _finger_mesh(L: float) -> ArrayMesh:
	var h := 0.2
	var th := 0.03
	var x0 := 0.06
	var tip := 0.14
	var outline := [Vector2(x0, -h / 2), Vector2(L - tip, -h / 2), Vector2(L, 0), Vector2(L - tip, h / 2), Vector2(x0, h / 2)]
	var faces := SurfaceTool.new()
	faces.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [1.0, -1.0]:
		var zf: float = th * 0.5 * side
		var n := Vector3(0, 0, side)
		var uv := func(p: Vector2) -> Vector2:
			var u := (p.x - x0) / (L - x0)
			return Vector2(u if side > 0 else 1.0 - u, 0.5 - p.y / h)
		var A: Vector2 = outline[0]
		var B: Vector2 = outline[1]
		var C: Vector2 = outline[2]
		var D: Vector2 = outline[3]
		var E: Vector2 = outline[4]
		MeshLib._tri(faces, Vector3(A.x, A.y, zf), Vector3(B.x, B.y, zf), Vector3(D.x, D.y, zf), n, uv.call(A), uv.call(B), uv.call(D))
		MeshLib._tri(faces, Vector3(A.x, A.y, zf), Vector3(D.x, D.y, zf), Vector3(E.x, E.y, zf), n, uv.call(A), uv.call(D), uv.call(E))
		MeshLib._tri(faces, Vector3(B.x, B.y, zf), Vector3(C.x, C.y, zf), Vector3(D.x, D.y, zf), n, uv.call(B), uv.call(C), uv.call(D))
	var mesh := ArrayMesh.new()
	faces.commit(mesh)
	var edges := SurfaceTool.new()
	edges.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in outline.size():
		var p: Vector2 = outline[k]
		var q: Vector2 = outline[(k + 1) % outline.size()]
		var e := q - p
		var n2 := Vector3(e.y, -e.x, 0).normalized()
		MeshLib._quad(edges, Vector3(p.x, p.y, th * 0.5), Vector3(q.x, q.y, th * 0.5), Vector3(q.x, q.y, -th * 0.5), Vector3(p.x, p.y, -th * 0.5), n2)
	edges.commit(mesh)
	return mesh


## Load lakes & rivers from water.json so tractors, bales, churches, and moor flora never spawn in water.
func _load_water_zones(world: WorldData) -> Dictionary:
	var lakes: Array = []
	var rivers: Array = []
	var txt := FileAccess.get_file_as_string(world.dir.path_join("water.json"))
	if txt != "":
		var data = JSON.parse_string(txt)
		if typeof(data) == TYPE_DICTIONARY:
			for lake in data.get("lakes", []):
				for ring in lake.get("outer", []):
					var pts := PackedVector2Array()
					for pt in ring:
						pts.append(Vector2(float(pt[0]), float(pt[1])))
					if pts.size() >= 3:
						lakes.append(pts)
			for rv in data.get("rivers", []):
				var rpts: Array = rv.get("pts", [])
				if rpts.size() >= 2:
					var hw := float(rv.get("width", 4.0)) * 0.5
					var segs := PackedVector2Array()
					for pt in rpts:
						segs.append(Vector2(float(pt[0]), float(pt[2]) if pt.size() >= 3 else float(pt[1])))
					rivers.append([segs, hw])
	return {"lakes": lakes, "rivers": rivers}


func _in_water(x: float, z: float, wz: Dictionary, pad := 5.0) -> bool:
	var p := Vector2(x, z)
	for poly: PackedVector2Array in wz.get("lakes", []):
		if Geometry2D.is_point_in_polygon(p, poly):
			return true
		for i in poly.size():
			var a := poly[i]
			var b := poly[(i + 1) % poly.size()]
			if Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) <= pad:
				return true
	for rv in wz.get("rivers", []):
		var segs: PackedVector2Array = rv[0]
		var r: float = float(rv[1]) + pad
		for i in segs.size() - 1:
			if Geometry2D.get_closest_point_to_segment(p, segs[i], segs[i + 1]).distance_to(p) <= r:
				return true
	return false


## Place a stone parish church in every village stretch (built-up stretch shorter than VILLAGE_LEN).
func _build_village_churches(world: WorldData, lib: MeshLib) -> void:
	# Worlds built since 2 Dec 2026 have their churches (church + walled churchyard) on builder plots among the
	# houses (builder houses.plan_landmarks, instance type house_church:*): world.json "landmarks" says so, even
	# when its list is empty (the builder found no room). Only older worlds get the churches placed here.
	if world.manifest.has("landmarks"):
		var lm = world.manifest["landmarks"]
		print("Village churches: %d on builder plots (none placed here)" % (lm.get("church", []).size() if lm is Dictionary else 0))
		return
	if not lib.near.has("village_church"):
		return
	var mesh: Mesh = lib.near["village_church"]
	var stretches := _light_stretches(world)
	var arms := world.arms_between(0.0, world.length)
	var xfs: Array[Transform3D] = []
	for st in stretches:
		var s0: float = st[0]
		var s1: float = st[1]
		if s1 - s0 >= VILLAGE_LEN or s1 - s0 < 40.0:
			continue
		var mid := 0.5 * (s0 + s1)
		var placed := false
		var step := 0.0
		while step <= (s1 - s0) * 0.45 and not placed:
			var s_cands := [mid] if step == 0.0 else [mid + step, mid - step]
			for s in s_cands:
				if placed:
					break
				if world.on_bridge(s) or world.in_turnaround(s, 14.0) or world.in_roundabout_stretch(s, 12.0):
					continue
				var pose := world.pose_at(s)
				var p: Vector3 = pose["pos"]
				var fwd: Vector3 = pose["flat_forward"]
				var right := fwd.cross(Vector3.UP).normalized()
				var side0 := -1.0 if fposmod(sin(s0 * 17.31) * 43758.5, 1.0) < 0.5 else 1.0
				for side: float in [side0, -side0]:
					var cx: float = p.x + right.x * side * 28.0
					var cz: float = p.z + right.z * side * 28.0
					if world.in_box(cx, cz, 12.0):
						continue
					if world.on_road(cx, cz, 12.5) or world.on_arms(arms, cx, cz):
						continue
					var ok := true
					var min_h := _ground(world, cx, cz)
					var max_h := min_h
					for ox: float in [-8.5, 8.5]:
						for oz: float in [-7.5, 7.5]:
							var wx: float = cx + fwd.x * ox + right.x * oz
							var wz: float = cz + fwd.z * ox + right.z * oz
							if world.on_road(wx, wz, 3.0) or world.on_arms(arms, wx, wz):
								ok = false
								break
							var h := _ground(world, wx, wz)
							min_h = minf(min_h, h)
							max_h = maxf(max_h, h)
						if not ok:
							break
					if not ok or (max_h - min_h) > 3.6 or min_h < 0.3:
						continue
					# Front of church (-Z in Godot glTF) faces the road (-right * side)
					var to_road: Vector3 = -right * side
					var yaw := atan2(-to_road.x, -to_road.z)
					var basis := Basis(Vector3.UP, yaw)
					xfs.append(Transform3D(basis, Vector3(cx, min_h - 0.15, cz)))
					print("Village church at km %.2f (side %.0f)" % [s / 1000.0, side])
					placed = true
					break
			step += 16.0
	if not xfs.is_empty():
		_add_instances(mesh, xfs)
		print("Village churches: %d placed" % xfs.size())


## Place multi-colour tractors and round hay bales in open farmland fields beside the road.
func _build_farmland_props(world: WorldData, lib: MeshLib) -> void:
	var tractors: Array = lib.get_meta("tractors", []) if lib.has_meta("tractors") else []
	var bale_mesh: Mesh = lib.near.get("hay_bale", null)
	# (5 Dec 2026) black-wrapped silage bales: about two field groups in five are silage instead of hay
	var silage_mesh: Mesh = lib.near.get("silage_bale", null)
	var silage_xfs: Array[Transform3D] = []
	if bale_mesh == null:
		bale_mesh = silage_mesh
	if tractors.is_empty() and bale_mesh == null:
		return
	var water_z := _load_water_zones(world)
	var arms := world.arms_between(0.0, world.length)
	var by_tractor := []
	for _i in tractors.size():
		by_tractor.append([] as Array[Transform3D])
	var bale_xfs: Array[Transform3D] = []     # hay, on grass fields (variant 4)
	var straw_xfs: Array[Transform3D] = []    # straw, on the wheat stubble (variant 0)
	var idx := 0
	var tot_t_log := 0
	var s := 140.0
	while s < world.length - 140.0:
		var h0 := fposmod(sin(s * 0.0173 + 3.1) * 43758.5453, 1.0)
		if not world.pavement_at(s, -1.0) and not world.pavement_at(s, 1.0) \
				and not world.on_bridge(s) and not world.in_turnaround(s, 14.0) \
				and not world.in_roundabout_stretch(s, 12.0):
			var pose := world.pose_at(s)
			var p: Vector3 = pose["pos"]
			var fwd: Vector3 = pose["flat_forward"]
			var right := fwd.cross(Vector3.UP).normalized()
			var side0 := -1.0 if h0 < 0.5 else 1.0
			var dist := 16.5 + 8.0 * fposmod(h0 * 7.13, 1.0)
			for side: float in [side0, -side0]:
				# Sync with hd_grass.gd field_variant: place bales & tractors on grass-with-bales (4) or wheat (0)
				var fvar: int = preload("res://scripts/hd_grass.gd").field_variant(s, side, world)    # (5 = Christmas trees: none)
				if fvar != 4 and fvar != 0:
					continue
				var cx: float = p.x + right.x * side * dist
				var cz: float = p.z + right.z * side * dist
				if world.in_box(cx, cz, 8.0) or world.on_road(cx, cz, 10.5) or world.on_arms(arms, cx, cz) or _in_water(cx, cz, water_z, 8.0):
					continue
				var min_h := _ground(world, cx, cz)
				var max_h := min_h
				var ok := true
				for ox: float in [-4.0, 4.0]:
					for oz: float in [-4.0, 4.0]:
						var wx: float = cx + fwd.x * ox + right.x * oz
						var wz: float = cz + fwd.z * ox + right.z * oz
						if world.on_road(wx, wz, 3.0) or world.on_arms(arms, wx, wz):
							ok = false
							break
						var gh := _ground(world, wx, wz)
						min_h = minf(min_h, gh)
						max_h = maxf(max_h, gh)
					if not ok:
						break
				if not ok or (max_h - min_h) >= 1.6 or absf(min_h - p.y) > 1.3 or min_h < 0.3:
					continue
				var yaw := atan2(fwd.x, fwd.z) + (h0 - 0.5) * 2.2
				var place_tractor := (not tractors.is_empty()) and (idx % 5 == 0)
				# (seasons, 5 Dec 2026) silage is wrapped grass: on grass fields only; the wheat's bales are straw
				var bales: Array[Transform3D] = straw_xfs if fvar == 0 else \
					(silage_xfs if silage_mesh != null and fposmod(h0 * 31.7, 1.0) < 0.55 else bale_xfs)
				if place_tractor:
					var ti := (idx / 5) % tractors.size()
					var ty := _ground(world, cx, cz) - 0.04
					(by_tractor[ti] as Array[Transform3D]).append(Transform3D(Basis(Vector3.UP, yaw), Vector3(cx, ty, cz)))
					if tot_t_log < 3:
						print("Farmland tractor #%d at km %.2f" % [ti, s / 1000.0])
						tot_t_log += 1
					if bale_mesh != null:
						for bi in 3:
							var ang := yaw + 1.1 + bi * 0.95
							var br := 2.6 + bi * 0.85
							var bx: float = cx + cos(ang) * br
							var bz: float = cz + sin(ang) * br
							if not world.on_road(bx, bz, 6.0) and not _in_water(bx, bz, water_z, 5.0):
								bales.append(Transform3D(Basis(Vector3.UP, ang * 1.3), Vector3(bx, _ground(world, bx, bz) - 0.04, bz)))
				elif bale_mesh != null:
					var count := 3 + (idx % 3)
					for bi in count:
						var ang := bi * 1.45 + h0 * 6.28
						var br := 1.4 + (bi % 2) * 1.7
						var bx: float = cx + cos(ang) * br
						var bz: float = cz + sin(ang) * br
						if not world.on_road(bx, bz, 6.0) and not _in_water(bx, bz, water_z, 5.0):
							bales.append(Transform3D(Basis(Vector3.UP, ang), Vector3(bx, _ground(world, bx, bz) - 0.04, bz)))
				idx += 1
				break
		s += 170.0
	var tot_t := 0
	for ti in tractors.size():
		var arr: Array[Transform3D] = by_tractor[ti]
		if not arr.is_empty():
			_add_instances(tractors[ti] as Mesh, arr)
			tot_t += arr.size()
	# Bales through the year (owner, 5 Dec 2026: "make all elements have seasonal effect"): hay from the June cut until
	# it is carted in November; straw from the wheat harvest (mid August) to late October; wrapped silage from the first
	# cut (late May) until it is fed out in March.
	var straw_mesh: Mesh = lib.near.get("hay_bale", null)
	if bale_mesh != null:
		_seasonal(_add_instances(bale_mesh, bale_xfs), 1.05, 2.7)
	if straw_mesh != null:
		_seasonal(_add_instances(straw_mesh, straw_xfs), 1.8, 2.6)
	if silage_mesh != null:
		_seasonal(_add_instances(silage_mesh, silage_xfs), 0.9, 4.25)
	if tot_t > 0 or not bale_xfs.is_empty() or not straw_xfs.is_empty():
		print("Farmland props: %d tractors (%d colours), %d hay bales, %d straw bales, %d silage bales" % [tot_t,
			tractors.size(), bale_xfs.size(), straw_xfs.size(), silage_xfs.size()])



## Place occasional weathered drystone moorland bothies / shepherd's barns on open ZONE_UPLAND hillsides.
func _build_moor_bothies(world: WorldData, lib: MeshLib) -> void:
	if not lib.near.has("moor_bothy"):
		return
	var mesh: Mesh = lib.near["moor_bothy"]
	var water_z := _load_water_zones(world)
	var arms := world.arms_between(0.0, world.length)
	var xfs: Array[Transform3D] = []
	var s := 450.0
	while s < world.length - 300.0:
		var h0 := fposmod(sin(s * 0.0113 + 5.7) * 43758.5453, 1.0)
		var side0 := -1.0 if h0 < 0.5 else 1.0
		var placed := false
		for side: float in [side0, -side0]:
			if world.zone_at(s, side) != WorldData.ZONE_UPLAND:
				continue
			if world.on_bridge(s) or world.in_turnaround(s, 14.0) or world.in_roundabout_stretch(s, 12.0):
				continue
			var pose := world.pose_at(s)
			var p: Vector3 = pose["pos"]
			var fwd: Vector3 = pose["flat_forward"]
			var right := fwd.cross(Vector3.UP).normalized()
			var dist := 26.0 + 12.0 * fposmod(h0 * 9.3, 1.0)
			var cx: float = p.x + right.x * side * dist
			var cz: float = p.z + right.z * side * dist
			if world.in_box(cx, cz, 10.0) or world.on_road(cx, cz, 12.0) or world.on_arms(arms, cx, cz) or _in_water(cx, cz, water_z, 8.0):
				continue
			var min_h := _ground(world, cx, cz)
			var max_h := min_h
			for ox: float in [-3.5, 3.5]:
				for oz: float in [-2.5, 2.5]:
					var gh := _ground(world, cx + fwd.x * ox + right.x * oz, cz + fwd.z * ox + right.z * oz)
					min_h = minf(min_h, gh)
					max_h = maxf(max_h, gh)
			if (max_h - min_h) > 3.2 or min_h < 0.5:
				continue
			var to_road: Vector3 = -right * side
			var yaw := atan2(-to_road.x, -to_road.z) + (h0 - 0.5) * 0.45
			xfs.append(Transform3D(Basis(Vector3.UP, yaw), Vector3(cx, min_h, cz)))
			placed = true
			break
		s += 950.0 if placed else 250.0
	if not xfs.is_empty():
		_add_instances(mesh, xfs)
		print("Moorland bothies: %d placed" % xfs.size())


## British regions (V-011, docs/british_regions.md S6): the farmyard for a farm at (x, z) by its region's farm weights
## (stone barns in the dales, black timber in the Weald, brick in the Midlands ...) over the tags that have a model, with
## the same roll r as before (so a farm keeps its pick on every load); among the models of the chosen tag, by where r
## falls in that tag's share. `vi`, today's pick, when the region gives no weight to any tag there is.
static func _regional_farm(world: WorldData, x: float, z: float, r: float, tags: PackedStringArray, vi: int) -> int:
	var fw = world.regions.region_at(x, z).get("farm")
	if typeof(fw) != TYPE_DICTIONARY:
		return vi
	var order := PackedStringArray()      # tags with a model, in model order
	var tot := 0.0
	for t in tags:
		if t != "" and not order.has(t):
			order.append(t)
			tot += maxf(float((fw as Dictionary).get(t, 0.0)), 0.0)
	if tot <= 0.0:
		return vi
	var at := r * tot
	var lo := 0.0
	var acc := 0.0
	var pick := ""
	for t in order:
		var w := maxf(float((fw as Dictionary).get(t, 0.0)), 0.0)
		if w <= 0.0:
			continue
		pick = t
		lo = acc
		acc += w
		if at < acc:
			break
	var ms := PackedInt32Array()
	for i in tags.size():
		if tags[i] == pick:
			ms.append(i)
	var f := clampf((at - lo) / maxf(acc - lo, 0.000001), 0.0, 0.999999)
	return ms[int(f * ms.size()) % ms.size()]

## Place British stone & slate rural farmsteads set back in open ZONE_RURAL pasture/farmland.
func _build_farmsteads(world: WorldData, lib: MeshLib) -> void:
	# Voxel farmyards (voxel_houses.gd "voxel_farms"; 26 x 18 m, front +Z) when installed, else the one old model.
	var vfarms: Array = lib.get_meta("voxel_farms", []) if lib.has_meta("voxel_farms") else []
	if not lib.near.has("farmstead") and vfarms.is_empty():
		return
	# British regions (V-011): each farmyard's tag (stone, timber, dutch, modern, brick; voxel_houses.gd from styles.json)
	var ftags: PackedStringArray = lib.get_meta("voxel_farm_tags", PackedStringArray()) if lib.has_meta("voxel_farm_tags") else PackedStringArray()
	var mesh: Mesh = lib.near.get("farmstead")
	var by_v: Array = []
	for i in vfarms.size():
		by_v.append([] as Array[Transform3D])
	var hx := 13.0 if not vfarms.is_empty() else 9.0
	var hz := 9.0 if not vfarms.is_empty() else 6.0
	var water_z := _load_water_zones(world)
	var arms := world.arms_between(0.0, world.length)
	var xfs: Array[Transform3D] = []
	var s := 600.0
	while s < world.length - 400.0:
		var h0 := fposmod(sin(s * 0.0137 + 9.2) * 43758.5453, 1.0)
		var side0 := -1.0 if h0 < 0.5 else 1.0
		var placed := false
		for side: float in [side0, -side0]:
			if world.zone_at(s, side) != WorldData.ZONE_RURAL or world.pavement_at(s, -1.0) or world.pavement_at(s, 1.0):
				continue
			# Only place British farmsteads on grass/pasture parcels (4), never inside arable crops
			var parcel := int(floor(s / 180.0))
			var fvar := int(abs(parcel * 73856093 ^ (19349663 if side > 0.0 else 83492791))) % 5
			if not (fvar in [0, 4, 5] if not vfarms.is_empty() else fvar == 4):   # pasture or hay meadow (voxel farms: owner wants to see them)
				continue
			# ... and not where the map has water, parks / gardens or built-up land (hd_grass.gd mark_farmland, 9 Dec 2026)
			if preload("res://scripts/hd_grass.gd").field_variant(s, side, world) == 6:
				continue
			if world.on_bridge(s) or world.in_turnaround(s, 16.0) or world.in_roundabout_stretch(s, 14.0):
				continue
			var pose := world.pose_at(s)
			var p: Vector3 = pose["pos"]
			var fwd: Vector3 = pose["flat_forward"]
			var right := fwd.cross(Vector3.UP).normalized()
			var dist := 34.0 + 10.0 * fposmod(h0 * 7.7, 1.0)
			var cx: float = p.x + right.x * side * dist
			var cz: float = p.z + right.z * side * dist
			if world.in_box(cx, cz, 14.0) or world.on_road(cx, cz, 16.0) or world.on_arms(arms, cx, cz) or _in_water(cx, cz, water_z, 14.0):
				continue
			var min_h := _ground(world, cx, cz)
			var max_h := min_h
			var sum_h := min_h
			var n_h := 1
			for ox: float in [-hx, 0.0, hx]:
				for oz: float in [-hz, 0.0, hz]:
					var gh := _ground(world, cx + fwd.x * ox + right.x * oz, cz + fwd.z * ox + right.z * oz)
					min_h = minf(min_h, gh)
					max_h = maxf(max_h, gh)
					sum_h += gh
					n_h += 1
			# voxel plots: level enough that their 0.8 m slab neither floats nor sinks its yard
			if (max_h - min_h) > (1.5 if not vfarms.is_empty() else 2.6) or min_h < 0.4:
				continue
			var to_road: Vector3 = -right * side
			var yaw := atan2(-to_road.x, -to_road.z) + (h0 - 0.5) * 0.35
			if vfarms.is_empty():
				xfs.append(Transform3D(Basis(Vector3.UP, yaw), Vector3(cx, min_h, cz)))
			else:
				# the voxel plots face +Z, the old model -Z; the plot's slab reaches 0.8 m under its ground line
				var vi := int(fposmod(sin(s * 0.0291 + 3.1) * 15731.7, 1.0) * vfarms.size()) % vfarms.size()
				if world.regions != null and ftags.size() == vfarms.size():
					vi = _regional_farm(world, cx, cz, fposmod(sin(s * 0.0291 + 3.1) * 15731.7, 1.0), ftags, vi)
				var fb := Basis(Vector3.UP, yaw + PI)
				(by_v[vi] as Array).append(Transform3D(fb, Vector3(cx, sum_h / n_h + 0.08, cz)))
				# no grass / crop cards in the yard (hd_grass honours world meta "grass_clear", 4 m cells)
				var gc: Dictionary = world.get_meta("grass_clear", {})
				for u: float in [-8.0, 0.0, 8.0]:
					var q := Vector3(cx, 0.0, cz) + fb.x * u
					for gx in range(floori((q.x - 10.0) / 4.0), floori((q.x + 10.0) / 4.0) + 1):
						for gz in range(floori((q.z - 10.0) / 4.0), floori((q.z + 10.0) / 4.0) + 1):
							var gk := Vector2i(gx, gz)
							if not gc.has(gk):
								gc[gk] = []
							(gc[gk] as Array).append([q.x, q.z, 10.0])
				world.set_meta("grass_clear", gc)
				var gf: Dictionary = world.get_meta("grass_clear_fixed", {})
				for gk in gc:
					gf[gk] = (gc[gk] as Array).duplicate()
				world.set_meta("grass_clear_fixed", gf)
				xfs.append(Transform3D())
			print("Farmstead at km %.2f (%.0f, %.0f)" % [s / 1000.0, cx, cz])
			placed = true
			break
		s += 1100.0 if placed else 260.0
	if not xfs.is_empty():
		if vfarms.is_empty():
			_add_instances(mesh, xfs)
		else:
			for i in vfarms.size():
				var lst: Array[Transform3D] = []
				lst.assign(by_v[i])
				if not lst.is_empty():
					_add_instances(vfarms[i], lst)
		print("Farmsteads: %d placed%s" % [xfs.size(), "" if vfarms.is_empty() else " (voxel farmyards %s)" % str(by_v.map(func(a): return (a as Array).size()))])
