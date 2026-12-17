class_name Road
extends Node3D
## Builds the road ribbon (with crown, shoulders and grass verges) from the route.

const EDGE_TRIM := 0.5   # m: how much nearer a mouth's corners the edge line runs than the builder's break
const ROAD_SHADER := preload("res://shaders/road.gdshader")
const PAVE_SHADER := preload("res://shaders/pavement.gdshader")
const CHUNK := 250   # samples per mesh chunk (~500 m)
var _styles := PackedInt32Array()   # pavement style per route sample (_pavements)

func build(world: WorldData, tex: SharedTextures) -> void:
	for c in get_children():
		c.queue_free()
	_tarmac_polys.clear()
	var mat := ShaderMaterial.new()
	mat.shader = ROAD_SHADER
	mat.set_shader_parameter("noise_tex", tex.noise)
	# HD-2D: under the pixel grass (hd_grass.gd) the verge strip is a darker ground green, so gaps don't glow
	mat.set_shader_parameter("verge_hd", preload("res://scripts/hd_grass.gd").enabled)
	if tex.extra.has("asphalt"):
		mat.set_shader_parameter("asphalt_tex", tex.extra["asphalt"])
		mat.set_shader_parameter("use_asphalt_tex", true)
	if tex.extra.has("road_strip"):
		mat.set_shader_parameter("strip_tex", tex.extra["road_strip"])
		mat.set_shader_parameter("use_strip", true)
	_set_boxes(mat, world)
	_season_data(world, mat, tex)
	_surface_styles(world, mat)
	_edge_styles(world, mat)
	mat.set_shader_parameter("drains", not OS.get_cmdline_user_args().has("--model-drains"))
	var bt0 := Time.get_ticks_msec()
	_banks(world)
	_falls_all(world)
	print("Verge banks: %s; falling verges: %s (%d ms)" % [world.get_meta("verge_bank_log", "off"),
		world.get_meta("verge_fall_log", "-"), Time.get_ticks_msec() - bt0])
	var rt0 := Time.get_ticks_msec()
	var rparts: Array = []
	var n := world.route_n
	var start := 0
	var stop := n - 1
	# a journey section draws only its own stretch: from the sample at its first cut to the one at its next
	if world.own_lo > -INF:
		start = clampi(roundi(world.own_lo / world.spacing), 0, n - 1)
	if world.own_hi < INF:
		stop = clampi(roundi(world.own_hi / world.spacing), 0, n - 1)
	while start < stop:
		var end := mini(start + CHUNK, stop)
		var mesh := _chunk(world, start, end)
		if mesh:
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
		start = end
	# Side roads (UK-style junctions): bell-mouths and stubs, same shader in arm mode.
	rparts.append("ribbon %d" % (Time.get_ticks_msec() - rt0)); rt0 = Time.get_ticks_msec()
	var arm_mat: ShaderMaterial = mat.duplicate()
	arm_mat.set_shader_parameter("mode", 1)
	_junction_marks(world, mat)
	rparts.append("marks %d" % (Time.get_ticks_msec() - rt0)); rt0 = Time.get_ticks_msec()
	var signalled: Dictionary = preload("res://scripts/street_xings.gd").plan(world)["signal_arms"]
	# Side roads in a junction box: the box paints their stop / give-way lines. A give-way road into
	# an unsignalled box keeps its triangle, moved out past the box's mouth (arm_gw_s).
	var boxed := {}      # arm index -> distance along the arm to its give-way line, or -1 = none
	var major_arms := {} # arm index -> true when arm is a straight-through main road continuation
	var box_plate := {}  # arm index -> its junction box's surface style (the arm wears it: no seam on the circle)
	var JB_gw := preload("res://scripts/junction_box.gd")
	for b in world.junction_boxes:
		var rd_gw: Array = JB_gw.layout(world, b)["roads"]
		var maj_gw: Array = JB_gw.major_pair(rd_gw)
		var top := 0.0
		for r in rd_gw:
			top = maxf(top, float(r.get("rank", 4.0)))
		var gw_x := {}       # road index -> where its give-way line crosses its centre line (junction_box.gd main_band)
		if not bool(b.get("signals", false)):
			var band_gw: Dictionary = JB_gw.main_band(world, b)
			for mi in band_gw.get("minor", []):
				gw_x[int(mi["ri"])] = mi["x"]
		for ri in rd_gw.size():
			var r: Dictionary = rd_gw[ri]
			var ai := int(r["arm"])
			if ai < 0:
				continue
			box_plate[ai] = _plate_at(float(b.get("s", 0.0)), world.spacing)
			var gw := -1.0
			var is_major := (ri in maj_gw) if not maj_gw.is_empty() else (float(r.get("rank", 4.0)) >= top and int(r["route"]) != 0)
			if is_major and float(r.get("rank", 4.0)) >= 6.0:
				major_arms[ai] = true
			var minor := not is_major
			if not bool(b.get("signals", false)) and minor and ai < world.junction_arms.size():
				var arm0: Dictionary = world.junction_arms[ai]
				var o := int(arm0["offset"]) * world.junction_stride + (world.junction_cols / 2) * world.junction_stride
				var J := Vector2(world.junction_verts[o], world.junction_verts[o + 2])
				var u: Vector2 = r["u"]
				var M := Vector2(float(b["x"]), float(b["z"])) + (r.get("o", Vector2.ZERO) as Vector2) + u * (float(r["t"]) + 0.4)
				if gw_x.has(ri):
					M = (gw_x[ri] as Vector2) + u * 0.85     # the outer give-way line, along the main road's edge
				gw = maxf((M - J).dot(u), 1.0)
			boxed[ai] = gw
	for arm in world.junction_arms:
		if not world.owns_s(float(arm.get("s", 0.0))):
			continue          # (a journey section: the side road belongs to the next / previous section)
		var am := _arm_mesh(world, arm)
		if am == null:
			continue
		var ai := MeshInstance3D.new()
		ai.mesh = am
		ai.material_override = arm_mat
		ai.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ai.set_instance_shader_parameter("arm_hw", float(arm["hw"]))
		ai.set_instance_shader_parameter("arm_surf", float(arm["surface"]))
		ai.set_instance_shader_parameter("arm_len", float(arm["length"]))
		# Respect OSM road hierarchy (arm["give_way"]) instead of forcing every crossing road to give way,
		# EXCEPT at roundabouts where nobody has priority — every arm entering a roundabout must give way.
		var ai_idx := world.junction_arms.find(arm)
		var on_rb := false
		if not world.roundabouts.is_empty():
			var o_arm := int(arm["offset"]) * world.junction_stride + (world.junction_cols / 2) * world.junction_stride
			var jp := Vector2(world.junction_verts[o_arm], world.junction_verts[o_arm + 2])
			for rb in world.roundabouts:
				if jp.distance_to(Vector2(float(rb["x"]), float(rb["z"]))) <= float(rb["r"]) + 12.0:
					on_rb = true
					break
		# at a roundabout segment_signs.gd paints the give-way line on the ring's outer circle (owner's rule 1)
		var prio: Dictionary = world.arm_priority(arm)
		var gw_on := (false if on_rb else bool(prio["arm_gives"])) and not signalled.has(ai_idx)
		var gw_s := float(arm["gw_s"])
		if boxed.has(ai_idx) and not on_rb:
			gw_on = float(boxed[ai_idx]) >= 0.0
			gw_s = maxf(gw_s, float(boxed[ai_idx]))
		ai.set_instance_shader_parameter("arm_give_way", 1.0 if gw_on else 0.0)
		ai.set_instance_shader_parameter("arm_gw_s", gw_s)
		var is_major := major_arms.has(ai_idx) or (not boxed.has(ai_idx) and not bool(prio["arm_gives"]))
		ai.set_instance_shader_parameter("arm_major", 0.0 if on_rb else (1.0 if is_major else 0.0))
		if box_plate.has(ai_idx):
			ai.set_instance_shader_parameter("arm_boxed", 1.0)
			ai.set_instance_shader_parameter("box_style", float(box_plate[ai_idx]))
		add_child(ai)
	rparts.append("arms %d" % (Time.get_ticks_msec() - rt0)); rt0 = Time.get_ticks_msec()
	_pavements(world, tex)
	rparts.append("pavements %d" % (Time.get_ticks_msec() - rt0)); rt0 = Time.get_ticks_msec()
	_arm_pavements(world, tex, boxed)
	rparts.append("arm pavements %d" % (Time.get_ticks_msec() - rt0)); rt0 = Time.get_ticks_msec()
	_junction_boxes(world, mat, tex)
	_rings(world, mat)
	plain_mat = mat.duplicate()
	plain_mat.set_shader_parameter("mode", 2)
	rparts.append("boxes %d" % (Time.get_ticks_msec() - rt0))
	print("Road build: " + ", ".join(rparts))

## The footway turns the corner into each side road (owner, 15 Nov 2026: "check where verges meet
## side roads, creates glitch": the main road's pavement - grass verge and all - stopped a few metres
## short of the mouth and left bare grass, and the side road had no kerb). Wherever the main road has
## a pavement on that side next to a corner, a kerbed pavement follows the side road's edge from the
## main road's kerb line round its corner and ARM_PAVE_LEN metres along it, in the street's style.
const ARM_PAVE_LEN := 18.0
const ARM_PAVE_BACK := 12.0    # m back along the main road the corner pavement starts (overlaps the main one)

func _arm_pavements(world: WorldData, tex: SharedTextures, boxed: Dictionary) -> void:
	if world.junction_arms.is_empty() or (world.zones_left.is_empty() and world.zones_right.is_empty()):
		return
	var mat := ShaderMaterial.new()
	mat.shader = PAVE_SHADER
	mat.set_shader_parameter("noise_tex", tex.noise)
	if tex.extra.has("pavement_strip"):
		mat.set_shader_parameter("strip_tex", tex.extra["pavement_strip"])
		mat.set_shader_parameter("use_strip", true)
	_pave_styles(mat, tex)
	_pave_grass(mat, tex)
	_set_boxes(mat, world)
	var styles := _styles
	var sig_arms: Dictionary = (preload("res://scripts/street_xings.gd").plan(world) as Dictionary).get("signal_arms", {})
	var cols := world.junction_cols
	var stv := world.junction_stride
	var V := world.junction_verts
	var W := WorldData.PAVE_W
	var K := WorldData.KERB_H
	var prof := [[-0.05, -0.03, -0.15], [-0.05, K, 0.0], [W, K + 0.03, W + 0.05], [W, -0.6, W + 0.7]]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := 0
	var n_cross := 0
	for ai in world.junction_arms.size():
		var arm: Dictionary = world.junction_arms[ai]
		if str(arm.get("kind", "road")) != "road" or boxed.has(ai) or arm.has("bridges") or not world.owns_s(float(arm.get("s", 0.0))):
			continue
		var rows := int(arm["rows"])
		var o := int(arm["offset"])
		if rows < 3 or (o + rows * cols) * stv > V.size():
			continue
		var sa := float(arm["s"])
		var side := float(arm["side"])
		var po := world.pose_at(sa)
		var fwd: Vector3 = po["flat_forward"]
		var layer: int = styles[clampi(int(sa / world.spacing), 0, world.route_n - 1)]
		var at := func(r: int, c: int) -> Vector3:
			var b := (o + r * cols + c) * stv
			return Vector3(V[b], V[b + 1], V[b + 2])
		for col in [1, cols - 2]:
			# Which way along the main road this corner lies; is there a pavement on that side there?
			var p0: Vector3 = at.call(0, col)
			var along := (p0 - (po["pos"] as Vector3)).dot(fwd)
			var dir := 1.0 if along > 0.0 else -1.0
			var found := false
			for q in [6.0, 9.0, 12.0]:
				if world.pavement_at(sa + dir * (float(arm["hw"]) + q), side):
					found = true
					break
			if not found:
				continue
			# The kerb line: ARM_PAVE_BACK m back along the main road's edge (to meet its pavement, which
			# stops short of the mouth), then the side road's edge round the corner and along it.
			var main_out: Vector3 = (fwd.cross(Vector3.UP) * side).normalized()
			var E: Array = []      # [point, which way is "away from the tarmac" (a hint)]
			# The lead-in along the main road follows its real (curved) edge, sample by sample. It used to
			# run in a straight line along the road's direction at the mouth, which on a bend cut up to
			# ~1.5 m into the carriageway (owner, 15 Nov 2026: "a lot of glitched sections where path
			# cross road"; pave_check.gd found 14 of them on Demo Loop).
			var s_p0 := sa + along
			for back in [ARM_PAVE_BACK, ARM_PAVE_BACK * 0.75, ARM_PAVE_BACK * 0.5, ARM_PAVE_BACK * 0.25]:
				var pb := world.pose_at(clampf(s_p0 + dir * float(back), 0.0, world.length))
				var ob: Vector3 = ((pb["flat_forward"] as Vector3).cross(Vector3.UP) * side).normalized()
				E.append([(pb["pos"] as Vector3) + ob * float(pb["half_width"]), ob, -1.0])
			for r in rows:
				var w := V[(o + r * cols) * stv + 4]
				if w > maxf(ARM_PAVE_LEN, float(arm.get("town", 0.0))):    # a built-up side street: its whole built-up length
					break
				var e: Vector3 = at.call(r, col)
				var hint: Vector3 = e - (at.call(r, cols / 2) as Vector3)
				hint.y = 0.0
				# The pavement ends where it would lie on ANOTHER side road's tarmac: a street mapped as a loop
				# (it meets the route at both ends, so each end is an arm and each runs into the other's mouth)
				# or a street crossing this one (5 Dec 2026, pave_check "pave_arm_corners on arm").
				if r > 0 and hint.length() > 0.01:
					var ho := hint.normalized()
					var p_mid := e + ho * (W * 0.5)
					var p_back := e + ho * W
					if _on_arm_tarmac(world, Vector2(p_mid.x, p_mid.z), ai) or _on_arm_tarmac(world, Vector2(p_back.x, p_back.z), ai):
						break
				E.append([e, hint if r > 0 else main_out, V[(o + r * cols + col) * stv + 5]])
			# Kerb points with their outward directions, then one pavement along them with the main
			# pavements' section (owner, 16 Nov 2026: "junction corners").
			var pts: Array = []
			var dms := PackedFloat32Array()
			for k in E.size():
				var e: Vector3 = E[k][0]
				var tg: Vector3 = (E[mini(k + 1, E.size() - 1)][0] as Vector3) - (E[maxi(k - 1, 0)][0] as Vector3)
				tg.y = 0.0
				if tg.length() < 0.05:
					continue
				var outw := tg.normalized().cross(Vector3.UP)
				if outw.dot(E[k][1]) < 0.0:
					outw = -outw
				pts.append([e + Vector3(0, 0.006, 0), outw])      # a hair above the main pavement where they overlap
				dms.append(float(E[k][2]))
			if pts.size() < 3:
				continue
			var arcs := _arcs(pts)
			var total := arcs[arcs.size() - 1]
			# Where people cross the side road: a dropped kerb with tactile paving just past the corner's
			# curve, where the side road's kerb runs straight again (buff; red at signals).
			var drops: Array = []
			for k in range(1, pts.size() - 1):
				if dms[k] < 2.5:
					continue
				var d0: Vector3 = (pts[k][0] as Vector3) - (pts[k - 1][0] as Vector3)
				var d1: Vector3 = (pts[k + 1][0] as Vector3) - (pts[k][0] as Vector3)
				d0.y = 0.0
				d1.y = 0.0
				if d0.normalized().dot(d1.normalized()) > 0.9995:
					var da := arcs[k] + 0.4
					if da + 2.4 + WorldData.DROP_KERB < total - 3.2:
						drops.append([da, da + 2.4, 2 if sig_arms.has(ai) else 4])
						n_cross += 1
					break
			faces += _pave_line(st, world, pts, drops, layer, -(atan2(fwd.z, fwd.x) + 10.0), 0.0, 3.0, PackedByteArray())
	print("Corner pavements at side roads: %d triangles, %d crossing points" % [faces, n_cross])
	if faces == 0:
		return
	var mi := MeshInstance3D.new()
	mi.name = "pave_arm_corners"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

## Is this point (world x / z) on a side road's carriageway (its arm grid without the verge columns)?
## `skip`: an arm index left out (a side road's own corner pavement asks about the others only).
var _tarmac_polys: Array = []
func _on_arm_tarmac(world: WorldData, p: Vector2, skip := -1) -> bool:
	if _tarmac_polys.is_empty():
		var cols := world.junction_cols
		var st := world.junction_stride
		for ai in world.junction_arms.size():
			var arm: Dictionary = world.junction_arms[ai]
			var rows := int(arm["rows"])
			var o := int(arm["offset"])
			if rows < 2 or cols < 4 or (o + rows * cols) * st > world.junction_verts.size():
				continue
			var poly := PackedVector2Array()
			for rr in rows:
				var bi := (o + rr * cols + 1) * st
				poly.append(Vector2(world.junction_verts[bi], world.junction_verts[bi + 2]))
			for rr in range(rows - 1, -1, -1):
				var bi := (o + rr * cols + cols - 2) * st
				poly.append(Vector2(world.junction_verts[bi], world.junction_verts[bi + 2]))
			var rect := Rect2(poly[0], Vector2.ZERO)
			for q in poly:
				rect = rect.expand(q)
			_tarmac_polys.append([rect, poly, ai])
		if _tarmac_polys.is_empty():
			_tarmac_polys.append([Rect2(), PackedVector2Array(), -1])
	for tp in _tarmac_polys:
		if int(tp[2]) != skip and (tp[0] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, tp[1]):
			return true
	return false

## The junction boxes' circles for the road and pavement shaders (they step aside inside them).
static func _set_boxes(m: ShaderMaterial, world: WorldData) -> void:
	var arr := PackedVector4Array()
	for b in world.junction_boxes:
		if arr.size() >= 24:
			break
		arr.append(Vector4(float(b["x"]), float(b["z"]), float(b["r"]), 0.0))
	while arr.size() < 24:
		arr.append(Vector4.ZERO)
	m.set_shader_parameter("jbox", arr)
	m.set_shader_parameter("jbox_n", mini(world.junction_boxes.size(), 24))

## The whole of every roundabout's ring as plain tarmac, just under the road ribbon (19 Nov 2026). The
## ribbon only covers the part of a ring the route is ridden over: the rest was drawn by side roads
## made from the ring's own map ways (give-way lines across the ring, pieces lying on one another), or
## not at all. A flat annulus from the island's edge to the ring's outer edge, at the ring's level,
## with a skirt into the ground round the outside. (Turning loops get one too: it fills the slivers
## between the way in and the way out.)
## The road's own tarmac without markings (shader mode 2), for other pieces of carriageway such as
## passing places (street_xings.gd).
var plain_mat: ShaderMaterial

const RL := preload("res://scripts/roundabout_layout.gd")

func _rings(world: WorldData, road_mat: ShaderMaterial) -> void:
	var rings: Array = world.rings()
	if rings.is_empty():
		return
	var mat: ShaderMaterial = road_mat.duplicate()
	mat.set_shader_parameter("mode", 2)
	for rg in rings:
		if not world.owns_s(float(((rg["passes"] as Array)[0] as Dictionary)["s0"])):
			continue
		var st := SurfaceTool.new()      # one mesh per ring: each shows its own stretch's surface (box_style)
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var c: Vector3 = rg["c"]
		var r: float = rg["r"]
		var hw: float = rg["hw"]
		var is_mini := RL.is_mini(rg)
		var r0 := 0.0 if is_mini else maxf(RL.island_r(rg) - 0.05, 0.0)    # to the island's kerb (owner's rule 2)
		var r1 := r + hw
		# Sit just above the route ribbon's 5 cm crown so the circulatory carriageway is ONE uniform,
		# equal-priority tarmac ring with no route-ribbon seam or tyre-track curve showing priority.
		var y_top := c.y + 0.054
		var y_edge := c.y - 0.012
		var r_blend := maxf(r1 - 0.45, r0 + 0.2)
		var n := clampi(int(TAU * r1 / 0.8), 24, 160)
		for k in n:
			var a0 := TAU * k / n
			var a1 := TAU * (k + 1) / n
			var d0 := Vector3(cos(a0), 0, sin(a0))
			var d1 := Vector3(cos(a1), 0, sin(a1))
			var p_top := Vector3(c.x, y_top, c.z)
			var p_edge := Vector3(c.x, y_edge, c.z)
			if r0 > 0.01:
				MeshLib._quad(st, p_top + d0 * r0, p_top + d1 * r0, p_top + d1 * r_blend, p_top + d0 * r_blend, Vector3.UP)
			else:
				var pc := Vector3(c.x, maxf(y_top, world.height_at(c.x, c.z) + 0.018), c.z)
				MeshLib._tri(st, pc, p_top + d1 * r_blend, p_top + d0 * r_blend, Vector3.UP)
			MeshLib._quad(st, p_top + d0 * r_blend, p_top + d1 * r_blend, p_edge + d1 * r1, p_edge + d0 * r1, Vector3.UP)
			MeshLib._quad(st, p_edge + d0 * r1, p_edge + d1 * r1, p_edge + d1 * (r1 + 0.5) - Vector3(0, 0.45, 0),
				p_edge + d0 * (r1 + 0.5) - Vector3(0, 0.45, 0), ((d0 + d1) * 0.5 + Vector3.UP * 0.6).normalized())
		var mi := MeshInstance3D.new()
		mi.name = "ring_tarmac"
		mi.mesh = st.commit()
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var ps: Array = rg.get("passes", [])
		if not ps.is_empty():
			mi.set_instance_shader_parameter("box_style", _plate_at((float(ps[0]["s0"]) + float(ps[0]["s1"])) * 0.5, world.spacing))
		add_child(mi)

## Square junction boxes (junction_box.gd): one tarmac piece over the whole circle (straight roads
## from the centre, tight kerbed corners, a skirt down into the ground round the kerbs), and in
## built-up areas a kerbed pavement round each corner like the route's own. Everything comes from
## JB.layout(): the corners already cut back to the half of the road that is ridden.
func _junction_boxes(world: WorldData, road_mat: ShaderMaterial, tex: SharedTextures) -> void:
	if world.junction_boxes.is_empty():
		return
	var JB := preload("res://scripts/junction_box.gd")
	var box_mat: ShaderMaterial = road_mat.duplicate()
	box_mat.set_shader_parameter("mode", 2)
	var pave_mat := ShaderMaterial.new()
	pave_mat.shader = PAVE_SHADER
	pave_mat.set_shader_parameter("noise_tex", tex.noise)
	if tex.extra.has("pavement_strip"):
		pave_mat.set_shader_parameter("strip_tex", tex.extra["pavement_strip"])
		pave_mat.set_shader_parameter("use_strip", true)
	_pave_styles(pave_mat, tex)
	_pave_grass(pave_mat, tex)
	var styles := _styles
	var W := WorldData.PAVE_W
	var LIFT := 0.012
	for b in world.junction_boxes:
		if not world.owns_s(float(b.get("s", 0.0))):
			continue
		var lay: Dictionary = JB.layout(world, b)
		var cs: Array = lay["corners"]
		var ring: PackedVector2Array = lay["outline"]
		if (cs.is_empty() and not lay.has("merged")) or ring.size() < 3:
			continue
		var C: Vector2 = JB.centre(b)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		if lay.has("merged"):
			_box_merged(world, b, lay, box_mat, LIFT)
		elif bool(lay["star"]):
			# Rings of points between the centre and the outline, each at the road's own level there, so
			# the tarmac follows the route's rise and fall across the box (one fan from the centre to
			# the outline was a flat cone: over a crest or a dip the road sank under it or stood off it).
			var levels := clampi(int(ceil(float(b["r"]) / 4.0)), 2, 5)
			var c3 := Vector3(C.x, JB.height(world, b, C) + LIFT, C.y)
			var prev: Array = []
			for lv in range(1, levels + 1):
				var f := float(lv) / float(levels)
				var cur: Array = []
				for p in ring:
					var q: Vector2 = C + (p - C) * f
					cur.append(Vector3(q.x, JB.height(world, b, q) + LIFT, q.y))
				for k in ring.size():
					var k1 := (k + 1) % ring.size()
					if lv == 1:
						MeshLib._tri(st, c3, cur[k1], cur[k], Vector3.UP)
					else:
						MeshLib._tri(st, prev[k], cur[k1], cur[k], Vector3.UP)
						MeshLib._tri(st, prev[k], prev[k1], cur[k1], Vector3.UP)
				prev = cur
		else:
			var tri := Geometry2D.triangulate_polygon(ring)
			for t in range(0, tri.size() - 2, 3):
				var v: Array = []
				for q in 3:
					var p := ring[tri[t + q]]
					v.append(Vector3(p.x, JB.height(world, b, p) + LIFT, p.y))
				MeshLib._tri(st, v[0], v[1], v[2], Vector3.UP)
		# Skirt down into the ground along the kerb lines (not across the mouths, where roads go on).
		for c in (cs if not lay.has("merged") else []):
			var kerb: PackedVector2Array = c["kerb"]
			var o2: Vector2 = c["o"]
			for k in kerb.size() - 1:
				var p0 := kerb[k]
				var p1 := kerb[k + 1]
				var a0 := Vector3(p0.x, JB.height(world, b, p0) + LIFT, p0.y)
				var a1 := Vector3(p1.x, JB.height(world, b, p1) + LIFT, p1.y)
				var dn := Vector3(0, -0.45, 0)
				var nrm := Vector3(p1.y - p0.y, 0, p0.x - p1.x).normalized()
				var mid := o2 - (p0 + p1) * 0.5
				if nrm.dot(Vector3(mid.x, 0, mid.y)) < 0.0:
					nrm = -nrm          # facing out of the tarmac, towards the corner block
				MeshLib._quad(st, a0, a1, a1 + dn, a0 + dn, nrm)
		if not lay.has("merged"):
			var mi := MeshInstance3D.new()
			mi.name = "box_tarmac_%d" % get_child_count()
			mi.mesh = st.commit()
			mi.material_override = box_mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.set_instance_shader_parameter("box_style", _plate_at(float(b.get("s", 0.0)), world.spacing))
			add_child(mi)
		# Corner pavements in built-up areas.
		var ps := SurfaceTool.new()
		ps.begin(Mesh.PRIMITIVE_TRIANGLES)
		var faces := 0
		var rd: Array = lay["roads"]
		for c in cs:
			if not JB.corner_town(world, b, c):
				continue
			var kerb: PackedVector2Array = c["kerb"]
			var o: Vector2 = c["o"]
			var kpts: Array = []
			var bad := PackedByteArray()
			for k in kerb.size():
				var p := kerb[k]
				var dir := (kerb[mini(k + 1, kerb.size() - 1)] - kerb[maxi(k - 1, 0)]).normalized()
				var outw := Vector2(-dir.y, dir.x)
				if c.has("out"):
					outw = (c["out"] as PackedVector2Array)[k]      # merged layout: away from the tarmac
				elif outw.dot(o - p) < 0.0:
					outw = -outw
				# The box draws its side roads straight from the centre, but past the circle the real side
				# road flares: leave out the pieces that would lie on it (pave_check.gd: 5 places on Demo Loop).
				var on_arm := false
				for f in [0.15, 0.5, 1.0]:
					var q2 := p + outw * (W * float(f))
					if q2.distance_to(Vector2(float(b["x"]), float(b["z"]))) > float(b["r"]) - 0.3 and _on_arm_tarmac(world, q2):
						on_arm = true
				bad.append(1 if on_arm else 0)
				kpts.append([Vector3(p.x, JB.height(world, b, p), p.y), Vector3(outw.x, 0, outw.y)])
			# Where people cross (owner, 16 Nov 2026: "junction corners"): on a big box a dropped kerb on
			# each leg just clear of the corner's curve; on a small one (legs of 2-3 m) the corner itself
			# is dropped, as at tight town corners. Red tactile paving at signals, buff elsewhere; none
			# where the road only turns (two roads, nothing to cross) or the kerb is one straight line.
			var drops: Array = []
			var kn := kerb.size()
			if bool(c.get("straight", false)) and rd.size() > 2:
				# The far kerb of a T-junction: a crossing point opposite each corner of the side road.
				var side_hw := 3.0
				for r0 in rd:
					if int(r0["route"]) == 0:
						side_hw = maxf(side_hw, float(r0["hw"]))
				var arcs0 := _arcs(kpts)
				var mid := arcs0[kn - 1] * 0.5
				var kc0 := 2 if bool(b.get("signals", false)) else 4
				if mid - side_hw - 3.1 > WorldData.DROP_KERB + 0.5:
					drops = [[mid - side_hw - 3.1, mid - side_hw - 0.7, kc0], [mid + side_hw + 0.7, mid + side_hw + 3.1, kc0]]
			elif kn >= 4 and rd.size() > 2:
				var arcs := _arcs(kpts)
				var lg: Vector2 = JB.legs(kerb)
				var f0 := lg.x
				var f1 := arcs[kn - 1] - lg.y
				var kc := 2 if bool(b.get("signals", false)) else 4
				var need := 3.0 + WorldData.DROP_KERB
				if lg.x >= need and lg.y >= need:
					drops = [[f0 - 2.7, f0 - 0.3, kc], [f1 + 0.3, f1 + 2.7, kc]]
				elif lg.x >= WorldData.DROP_KERB + 0.3 and lg.y >= WorldData.DROP_KERB + 0.3 and f1 - f0 < 6.0:
					drops = [[f0 - 0.15, f1 + 0.15, kc]]
			# the paving is laid square to the route; a leg along a side road sinks to the road at its
			# end (nothing carries on beyond the box), a leg along the route joins its pavement
			var pang := 0.0
			for r0 in rd:
				if int(r0["route"]) != 0:
					pang = atan2((r0["u"] as Vector2).y, (r0["u"] as Vector2).x)
					break
			var scode: int = styles[clampi(int(float(b["s"]) / world.spacing), 0, world.route_n - 1)]
			faces += _pave_line(ps, world, kpts, drops, scode, -(pang + 10.0),
				1.5 if int(rd[int(c["a"])]["route"]) == 0 else 0.0, 1.5 if int(rd[int(c["b"])]["route"]) == 0 else 0.0, bad)
		if faces > 0:
			var pm := MeshInstance3D.new()
			pm.name = "pave_box_%d" % get_child_count()
			pm.mesh = ps.commit()
			var bm: ShaderMaterial = pave_mat.duplicate()
			pm.material_override = bm
			pm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(pm)

## The merged junction box (junction_box.gd layout, 5 Dec 2026): the tarmac pieces laid on a 1.5 m grid
## (cells cut to the outline) so the surface follows the route's and the side roads' own levels across
## the box, and outside the towns' corners a verge round each kerb like the ribbon's own (level grass,
## then down under the ground: BOX_VERGE), road shader mode 2 with `box_verge`. The old 0.45 m skirt stood out of
## the ground as a dark wall wherever the box sat above it (Demo Loop km 4.62 / 11.86).
const BOX_CELL := 1.5
## (offset from the kerb, highest, lowest): each row lies just under the ground (12 cm) but no higher than
## the first number (never above the tarmac) and no lower than the second (a grass bank sloping about 1 in
## 1.7). So a worn lip shows at the kerb and the band tucks under the ground at once where the ground is near
## the road (the ground cover doesn't grow inside a box, so a wide verge read as a bare green strip beside the
## grassed ribbon verges), and where the ground lies well below the road a bank slopes down to it (a straight
## drop showed as a dark wall round the kerbs: New file 1 km 7.12 / 10.62).
const BOX_VERGE := [[0.0, 0.0, 0.0], [0.25, -0.02, -0.02], [0.5, -0.05, -0.15], [1.0, -0.08, -0.45], [1.6, -0.1, -0.8],
	[2.4, -0.12, -1.3], [3.4, -0.14, -1.9]]
const BOX_VERGE_HANG := 0.8   # m: ground this far below the band's lowest outer row = no band there (it would float)

func _box_merged(world: WorldData, b: Dictionary, lay: Dictionary, box_mat: ShaderMaterial, lift: float) -> void:
	var JB := preload("res://scripts/junction_box.gd")
	var hc := {}
	var H := func(p: Vector2) -> Vector3:
		var key := Vector2i(roundi(p.x * 500.0), roundi(p.y * 500.0))
		if not hc.has(key):
			hc[key] = JB.height(world, b, p) + lift
		return Vector3(p.x, float(hc[key]), p.y)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tris := 0
	for pc in lay["pieces"]:
		tris += _grid_fill(st, pc, BOX_CELL, H)
	if tris > 0:
		var mi := MeshInstance3D.new()
		mi.name = "box_tarmac_%d" % get_child_count()
		mi.mesh = st.commit()
		mi.material_override = box_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_instance_shader_parameter("box_style", _plate_at(float(b.get("s", 0.0)), world.spacing))
		add_child(mi)
	var vt := SurfaceTool.new()
	vt.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vn := 0
	for c in lay["corners"]:
		if JB.corner_town(world, b, c):
			continue          # a kerbed corner pavement goes here
		var kerb: PackedVector2Array = c["kerb"]
		var outs: PackedVector2Array = c["out"]
		var n := kerb.size()
		# how far out the verge can reach before it folds over itself round a tight kerb
		var reach := PackedFloat32Array()
		reach.resize(n)
		for k in n:
			var r := 9.0
			if k > 0 and k < n - 1:
				var d0 := kerb[k] - kerb[k - 1]
				var d1 := kerb[k + 1] - kerb[k]
				var turn := -d0.normalized().cross(d1.normalized())
				if turn > 0.005:
					r = 0.9 * 0.5 * (d0.length() + d1.length()) / asin(clampf(turn, 0.0, 1.0))
			reach[k] = r
		var rows: Array = []
		var hangs := PackedByteArray()     # 1 = the band's outer edge would hang in the air (water, a bridge's span)
		hangs.resize(n)
		for k in n:
			var rk := reach[k]
			for j in range(maxi(0, k - 2), mini(n, k + 3)):
				rk = minf(rk, reach[j])
			var top: Vector3 = H.call(kerb[k])
			var row: Array = []
			for j in BOX_VERGE.size():
				var pr: Array = BOX_VERGE[j]
				var off := minf(float(pr[0]), rk)
				var q := kerb[k] + outs[k] * off
				var dy := float(pr[1])
				if j >= 2:
					var g := world.height_at(q.x, q.y) - top.y - 0.12
					dy = clampf(g, float(pr[2]), float(pr[1]))
					if j == BOX_VERGE.size() - 1 and g < float(pr[2]) - BOX_VERGE_HANG:
						hangs[k] = 1
				row.append([Vector3(q.x, top.y + dy, q.y), Color(0, minf(off / 2.6, 1.0), 0)])
			rows.append(row)
		for k in n - 1:
			# Where the ground falls away far below the band (a river beside a bridge at the box: Demo Loop km
			# 12.30) the band would be a flat green sheet in mid-air: left out there, like the ribbon's verge
			# pulls in to the parapet on a bridge (5 Dec 2026).
			if hangs[k] == 1 or hangs[k + 1] == 1:
				continue
			for j in BOX_VERGE.size() - 1:
				var a: Array = rows[k][j]
				var b1: Array = rows[k + 1][j]
				var c1: Array = rows[k + 1][j + 1]
				var d: Array = rows[k][j + 1]
				_tri_c(vt, a, b1, c1)
				_tri_c(vt, a, c1, d)
				vn += 2
	if vn > 0:
		var vm := MeshInstance3D.new()
		vm.name = "box_verge_%d" % get_child_count()
		vm.mesh = vt.commit()
		vm.material_override = box_mat
		vm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		vm.set_instance_shader_parameter("box_verge", 1.0)
		vm.set_instance_shader_parameter("box_style", _plate_at(float(b.get("s", 0.0)), world.spacing))
		add_child(vm)

## A triangle of [position, colour] pairs facing up (Godot's front faces are clockwise from above).
static func _tri_c(st: SurfaceTool, a: Array, b: Array, c: Array) -> void:
	var pa: Vector3 = a[0]
	var pb: Vector3 = b[0]
	var pc: Vector3 = c[0]
	if (pb - pa).cross(pc - pa).dot(Vector3.UP) > 0.0:
		var t := b
		b = c
		c = t
	for v in [a, b, c]:
		st.set_normal(Vector3.UP)
		st.set_color(v[1])
		st.set_uv(Vector2.ZERO)
		st.add_vertex(v[0])

## Fill a polygon with triangles on a grid of `cell` (whole cells inside it as two triangles, cells its
## outline crosses cut to it), heights from H(Vector2) -> Vector3. Returns the triangle count.
static func _grid_fill(st: SurfaceTool, piece: PackedVector2Array, cell: float, H: Callable) -> int:
	var n := piece.size()
	if n < 3:
		return 0
	var lo := piece[0]
	var hi := piece[0]
	for p in piece:
		lo = lo.min(p)
		hi = hi.max(p)
	var edge := {}
	for k in n:
		var a := piece[k]
		var c := piece[(k + 1) % n]
		var steps := maxi(1, int(ceil(a.distance_to(c) / (cell * 0.3))))
		for i in steps + 1:
			var p := a.lerp(c, float(i) / float(steps))
			for off in [Vector2(-0.06, -0.06), Vector2(0.06, -0.06), Vector2(-0.06, 0.06), Vector2(0.06, 0.06)]:
				var q: Vector2 = p + off
				edge[Vector2i(int(floor(q.x / cell)), int(floor(q.y / cell)))] = true
	var cnt := 0
	for gx in range(int(floor(lo.x / cell)), int(floor(hi.x / cell)) + 1):
		for gz in range(int(floor(lo.y / cell)), int(floor(hi.y / cell)) + 1):
			var x0 := float(gx) * cell
			var z0 := float(gz) * cell
			var sq := PackedVector2Array([Vector2(x0, z0), Vector2(x0 + cell, z0), Vector2(x0 + cell, z0 + cell), Vector2(x0, z0 + cell)])
			if not edge.has(Vector2i(gx, gz)):
				if Geometry2D.is_point_in_polygon(Vector2(x0 + cell * 0.5, z0 + cell * 0.5), piece):
					var v: Array = [H.call(sq[0]), H.call(sq[1]), H.call(sq[2]), H.call(sq[3])]
					MeshLib._tri(st, v[0], v[1], v[2], Vector3.UP)
					MeshLib._tri(st, v[0], v[2], v[3], Vector3.UP)
					cnt += 2
				continue
			for part in Geometry2D.intersect_polygons(sq, piece):
				if Geometry2D.is_polygon_clockwise(part) or part.size() < 3:
					continue
				var tri := Geometry2D.triangulate_polygon(part)
				if tri.is_empty():
					for k in range(1, part.size() - 1):
						tri.append_array([0, k, k + 1])
				for t in range(0, tri.size() - 2, 3):
					MeshLib._tri(st, H.call(part[tri[t]]), H.call(part[tri[t + 1]]), H.call(part[tri[t + 2]]), Vector3.UP)
					cnt += 1
	return cnt

## Raised pavements with granite kerbs through towns (WorldData.pavement_at): a kerb face, the
## paved top (WorldData.PAVE_W wide, rising slightly away from the road) and a skirt at the back
## down into the ground. Breaks at side-road mouths and bridges, with closed ends.
func _pavements(world: WorldData, tex: SharedTextures) -> void:
	if world.zones_left.is_empty() and world.zones_right.is_empty():
		return
	var mat := ShaderMaterial.new()
	mat.shader = PAVE_SHADER
	mat.set_shader_parameter("noise_tex", tex.noise)
	if tex.extra.has("pavement_strip"):   # the owner's pavement + kerb texture
		mat.set_shader_parameter("strip_tex", tex.extra["pavement_strip"])
		mat.set_shader_parameter("use_strip", true)
	_pave_styles(mat, tex)
	# pavement_at is costly (it tests across the footway's depth): once per sample and side, shared.
	var pave := {-1.0: PackedByteArray(), 1.0: PackedByteArray()}
	for sd: float in [-1.0, 1.0]:
		var pb := PackedByteArray()
		pb.resize(world.route_n)
		for i in world.route_n:
			var ps: float = world.route[i * WorldData.ROUTE_STRIDE + 7]
			pb[i] = 1 if world.owns_s(ps) and world.pavement_at(ps, sd) else 0
		pave[sd] = pb
	var style := _street_styles(world, pave)
	_styles = style                    # reused by _arm_pavements and _junction_boxes (built after this)
	_pave_grass(mat, tex)                  # verges: the terrain's own grass
	_set_boxes(mat, world)
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var W := WorldData.PAVE_W
	var K := WorldData.KERB_H
	# Cross-sections at every route sample and wherever a dropped kerb starts or ends
	# (WorldData.pave_drops: the houses' drives, crossings), lerped between the samples' own rows so
	# the kerb line stays on the road's edge. See _pave_row for the section itself.
	var DK := WorldData.DROP_KERB
	for side: float in [-1.0, 1.0]:
		var pb: PackedByteArray = pave[side]
		# Run ends (owner, 16 Nov 2026: "improve relationship with other elements"; a footway used to
		# stop as a square block): the pavement ramps down to the road over its last ~4 m.
		var endf := PackedFloat32Array()
		endf.resize(world.route_n)
		var run := 0
		for i in world.route_n:
			run = run + 1 if pb[i] == 1 else 0
			endf[i] = float(run)
		run = 0
		for i in range(world.route_n - 1, -1, -1):
			run = run + 1 if pb[i] == 1 else 0
			var dmin := minf(endf[i], float(run))
			endf[i] = 0.15 if dmin <= 1.0 else (0.62 if dmin <= 2.0 else 1.0)
		var frames: Array = []        # per sample with pavement: [centre, outward, hw, verge, end factor, s]
		frames.resize(world.route_n)
		for i in world.route_n:
			if pb[i] == 1:
				var ip := maxi(i - 2, 0)
				var inx := mini(i + 2, world.route_n - 1)
				var fwd := Vector2(R[inx * S] - R[ip * S], R[inx * S + 2] - R[ip * S + 2]).normalized()
				var sv: float = R[i * S + 7]
				var fo := Vector3(-fwd.y, 0, fwd.x) * side
				var fvw := world.verge_at(sv, side)
				var fq := Vector3(R[i * S], 0, R[i * S + 2]) + fo * (float(R[i * S + 4]) + W + fvw + 0.55)
				frames[i] = [Vector3(R[i * S], R[i * S + 1], R[i * S + 2]), fo, float(R[i * S + 4]), fvw, endf[i], sv,
					world.height_at(fq.x, fq.z) - R[i * S + 1]]
		var drops := world.pave_drops(side)
		var di := 0
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var faces := 0
		var n_drop := 0
		for i in world.route_n - 1:
			if frames[i] == null and frames[i + 1] == null:
				continue
			if frames[i] == null or frames[i + 1] == null:
				# a run starts or ends: close its (by now very low) cross-section
				var fe: Array = frames[i] if frames[i] != null else frames[i + 1]
				var cap := _pave_row(fe, fe, 0.0, [], W, K)
				var o: Vector3 = fe[1]
				var cn := Vector3(-o.z, 0, o.x) * side * (1.0 if frames[i] != null else -1.0)
				for j in range(1, 7):
					_ptri(st, cn, [cap[0][0], cap[j][0], cap[j + 1][0]], [Vector2(cap[0][1], cap[0][3]), Vector2(cap[j][1], cap[j][3]),
						Vector2(cap[j + 1][1], cap[j + 1][3])], [cap[0][2], cap[j][2], cap[j + 1][2]], style[i])
				continue
			var f0: Array = frames[i]
			var f1: Array = frames[i + 1]
			var s0: float = f0[5]
			var s1: float = f1[5]
			while di < drops.size() and float(drops[di][1]) + DK < s0:
				di += 1
			var ts: Array = [0.0, 1.0]
			var near: Array = []
			var k := di
			while k < drops.size() and float(drops[k][0]) - DK < s1:
				near.append(drops[k])
				for bp: float in [float(drops[k][0]) - DK, float(drops[k][0]), float(drops[k][1]), float(drops[k][1]) + DK]:
					if bp > s0 + 0.01 and bp < s1 - 0.01:
						ts.append((bp - s0) / (s1 - s0))
				k += 1
			ts.sort()
			var o2: Vector3 = f0[1]
			var norms := [(-o2 + Vector3.UP * 0.2).normalized(), (-o2 + Vector3.UP).normalized(), Vector3.UP, Vector3.UP,
				Vector3.UP, (o2 * 0.31 + Vector3.UP * 0.5).normalized(), o2]
			var prow := _pave_row(f0, f1, 0.0, near, W, K)
			for q in range(1, ts.size()):
				var row := _pave_row(f0, f1, float(ts[q]), near, W, K)
				var sm := lerpf(s0, s1, (float(ts[q - 1]) + float(ts[q])) * 0.5)
				var kind := 0
				for d in near:
					if sm > float(d[0]) - DK and sm < float(d[1]) + DK:
						kind = int(d[2]) if (sm >= float(d[0]) and sm <= float(d[1])) else 3
				if kind > 0:
					n_drop += 1
				var code := style[i] + 8 * kind
				for j in 7:
					var pa: Array = prow[j]
					var pb2: Array = prow[j + 1]
					var pc: Array = row[j + 1]
					var pd: Array = row[j]
					var nj: Vector3 = norms[j]
					_ptri(st, nj, [pa[0], pb2[0], pc[0]], [Vector2(pa[1], pa[3]), Vector2(pb2[1], pb2[3]), Vector2(pc[1], pc[3])],
						[pa[2], pb2[2], pc[2]], code)
					_ptri(st, nj, [pa[0], pc[0], pd[0]], [Vector2(pa[1], pa[3]), Vector2(pc[1], pc[3]), Vector2(pd[1], pd[3])],
						[pa[2], pc[2], pd[2]], code)
				faces += 14
				prow = row
		if faces == 0:
			continue
		print("Pavement %s: %d triangles, %d dropped pieces (%d drops listed)" % ["left" if side < 0.0 else "right", faces, n_drop, drops.size()])
		var mesh := st.commit()
		var mi := MeshInstance3D.new()
		mi.name = "pave_main_%s" % ("left" if side < 0.0 else "right")
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)

## Verges and the grass bank behind a pavement: the terrain's own grass. Every pavement material needs it
## (5 Dec 2026: the corner pavements at side roads and junction boxes had none, so their banks and verges
## showed the shader's flat fallback green - the pale lime wedges at nearly every town junction).
static func _pave_grass(mat: ShaderMaterial, tex: SharedTextures) -> void:
	if tex.has_albedo:
		mat.set_shader_parameter("grass_tex", tex.albedo_array)
		mat.set_shader_parameter("use_grass_tex", true)
		var gt: Color = SharedTextures.LAYER_TEXTURE_TINT[0]
		mat.set_shader_parameter("grass_tint", Vector3(gt.r, gt.g, gt.b))

## One cross-section of a main pavement, t of the way from sample frame f0 to f1 (see _pavements):
## rows of [position, u, verge width, s] for
##   0 kerb foot, 1 top of the (slightly battered) face, 2 the kerb's front arris after a 12 mm
##   chamfer (u = 0), 3 back of the kerb (125 mm), 4 the ramp line 0.9 m back, 5 back of the paving,
##   6 foot of the grass bank, 7 bottom of the skirt under the ground.
## u = metres across the top from the arris (pavement.gdshader's zones). `near` = the dropped
## stretches around ([s0, s1, kind]): the kerb comes down to a 25 mm upstand over DROP_KERB either
## side and the footway ramps down to it between rows 3 and 4. The bank (owner: "improve relationship
## with other elements") takes the paving's back edge down to the ground 0.1 m below the road, which
## used to be a 0.25 m cliff above every lawn.
static func _pave_row(f0: Array, f1: Array, t: float, near: Array, W: float, K: float) -> Array:
	var DK := WorldData.DROP_KERB
	var c: Vector3 = (f0[0] as Vector3).lerp(f1[0] as Vector3, t)
	var out: Vector3 = (f0[1] as Vector3).lerp(f1[1] as Vector3, t).normalized()
	var hw := lerpf(float(f0[2]), float(f1[2]), t)
	var vw := lerpf(float(f0[3]), float(f1[3]), t)
	var hf := lerpf(float(f0[4]), float(f1[4]), t)
	var s := lerpf(float(f0[5]), float(f1[5]), t)
	var dr := 0.0
	for d in near:
		dr = maxf(dr, minf(clampf((s - (float(d[0]) - DK)) / DK, 0.0, 1.0), clampf((float(d[1]) + DK - s) / DK, 0.0, 1.0)))
	return _section(c + out * hw, out, vw, hf, dr, s, W, K, lerpf(float(f0[6]), float(f1[6]), t))

## The section itself at one station. c = the road's edge at road level, out = unit outward, vw = verge
## width, hf = how much of its height the pavement has here (run ends ramp down), dr = how far the kerb
## is dropped (0..1), s = distance along (UV.y), foot = the ground's height at the bank's foot relative
## to c.y: the bank runs down to it (about 1 in 2, 0.5-1.6 m wide), so the back of a pavement meets
## the ground wherever that is (beside junctions it can be 0.5 m down, which showed as a pale wall).
static func _section(c: Vector3, out: Vector3, vw: float, hf: float, dr: float, s: float, W: float, K: float, foot: float) -> Array:
	var kfull := K * hf
	var kk := lerpf(kfull, minf(0.025, kfull), dr)
	var ub := W + vw + 0.05
	var yb := (K + 0.03) * hf
	var ur := minf(1.025, ub - 0.3)
	var yr := lerpf(kfull, yb, ur / ub)
	var fy := clampf(foot - 0.06, -1.2, yb - 0.05)
	var bw := clampf((yb - fy) * 2.0, 0.5, 1.6)
	var pts := [[-0.075, -0.03, -0.15], [-0.062, kk - 0.012, -0.012], [-0.05, kk, 0.0], [0.075, kk, 0.125], [ur - 0.05, yr, ur],
		[ub - 0.05, yb, ub], [ub - 0.05 + bw, fy, ub + 0.5], [ub - 0.05 + bw, fy - 0.55, ub + 1.04]]
	var row: Array = []
	for p in pts:
		row.append([c + out * float(p[0]) + Vector3(0, float(p[1]), 0), float(p[2]), vw, s])
	return row

## Distance along a kerb line's points ([[point, outward], ...]).
static func _arcs(pts: Array) -> PackedFloat32Array:
	var arc := PackedFloat32Array([0.0])
	for k in range(1, pts.size()):
		var a: Vector3 = pts[k - 1][0]
		var b: Vector3 = pts[k][0]
		arc.append(arc[k - 1] + Vector2(b.x - a.x, b.z - a.z).length())
	return arc

## pavement.gdshader's code bits for a piece's kind: 1 a drive's crossover, 2 red tactile (controlled
## crossing), 3 the sloping kerbs beside a drop, 4 buff tactile (uncontrolled crossing).
static func _kind_code(kind: int) -> int:
	return [0, 8, 16, 24, 16 + 128][clampi(kind, 0, 4)]

## A kerbed pavement along a kerb line (junction corners, side roads' corners) with the main
## pavements' section. pts = [[kerb point at road level, unit outward], ...]; drops = [[a, b, kind],
## ...] in metres along the line (the kerb drops to 25 mm between a and b, sloping over DROP_KERB
## either side); code = the street's style; uv2x = the paving's lay (see pavement.gdshader "planar");
## ramp0 / ramp1 = metres over which the pavement rises from the road at its start / sinks to it at
## its end (0 = it joins another pavement there); bad = per point, 1 where this pavement would lie on
## another road (those pieces are left out). Returns the triangles added.
func _pave_line(st: SurfaceTool, world: WorldData, pts: Array, drops: Array, code: int, uv2x: float,
		ramp0: float, ramp1: float, bad: PackedByteArray) -> int:
	var n := pts.size()
	if n < 2:
		return 0
	var W := WorldData.PAVE_W
	var K := WorldData.KERB_H
	var DK := WorldData.DROP_KERB
	var arc := _arcs(pts)
	var L := arc[n - 1]
	var foot := PackedFloat32Array()
	for k in n:
		var fp: Vector3 = (pts[k][0] as Vector3) + (pts[k][1] as Vector3) * (W + 0.55)
		foot.append(world.height_at(fp.x, fp.z) - (pts[k][0] as Vector3).y)
	var faces := 0
	var ends: Array = [null, null]
	for k in n - 1:
		var a0 := arc[k]
		var a1 := arc[k + 1]
		if a1 - a0 < 0.01:
			continue
		var skip := bad.size() == n and (bad[k] == 1 or bad[k + 1] == 1)
		var ts: Array = [0.0, 1.0]
		var bps: Array = [ramp0, L - ramp1]
		for d in drops:
			bps.append_array([float(d[0]) - DK, float(d[0]), float(d[1]), float(d[1]) + DK])
		for bp: float in bps:
			if bp > a0 + 0.01 and bp < a1 - 0.01:
				ts.append((bp - a0) / (a1 - a0))
		ts.sort()
		var prow: Array = []
		var ps := 0.0
		for q in ts.size():
			var t: float = ts[q]
			var sv := lerpf(a0, a1, t)
			var c: Vector3 = (pts[k][0] as Vector3).lerp(pts[k + 1][0] as Vector3, t)
			var o: Vector3 = (pts[k][1] as Vector3).lerp(pts[k + 1][1] as Vector3, t).normalized()
			var hf := 1.0
			if ramp0 > 0.0:
				hf = minf(hf, lerpf(0.15, 1.0, clampf(sv / ramp0, 0.0, 1.0)))
			if ramp1 > 0.0:
				hf = minf(hf, lerpf(0.15, 1.0, clampf((L - sv) / ramp1, 0.0, 1.0)))
			var dr := 0.0
			for d in drops:
				dr = maxf(dr, minf(clampf((sv - (float(d[0]) - DK)) / DK, 0.0, 1.0), clampf((float(d[1]) + DK - sv) / DK, 0.0, 1.0)))
			var row := _section(c, o, 0.0, hf, dr, sv, W, K, lerpf(foot[k], foot[k + 1], t))
			if ends[0] == null:
				ends[0] = [row, o]
			ends[1] = [row, o]
			if q > 0 and not skip:
				var sm := (ps + sv) * 0.5
				var kind := 0
				for d in drops:
					if sm > float(d[0]) - DK and sm < float(d[1]) + DK:
						kind = int(d[2]) if (sm >= float(d[0]) and sm <= float(d[1])) else 3
				var kc := code + _kind_code(kind)
				var norms := [(-o + Vector3.UP * 0.2).normalized(), (-o + Vector3.UP).normalized(), Vector3.UP, Vector3.UP,
					Vector3.UP, (o * 0.31 + Vector3.UP * 0.5).normalized(), o]
				for j in 7:
					var pa: Array = prow[j]
					var pb: Array = prow[j + 1]
					var pc: Array = row[j + 1]
					var pd: Array = row[j]
					var nj: Vector3 = norms[j]
					_ptri(st, nj, [pa[0], pb[0], pc[0]], [Vector2(pa[1], pa[3]), Vector2(pb[1], pb[3]), Vector2(pc[1], pc[3])],
						[uv2x, uv2x, uv2x], kc)
					_ptri(st, nj, [pa[0], pc[0], pd[0]], [Vector2(pa[1], pa[3]), Vector2(pc[1], pc[3]), Vector2(pd[1], pd[3])],
						[uv2x, uv2x, uv2x], kc)
				faces += 14
			prow = row
			ps = sv
	# close both ends
	for e in 2:
		if ends[e] == null:
			continue
		var cap: Array = ends[e][0]
		var eo: Vector3 = ends[e][1]
		var cn := Vector3(-eo.z, 0, eo.x)
		for flip in [1.0, -1.0]:
			for j in range(1, 7):
				_ptri(st, cn * flip, [cap[0][0], cap[j][0], cap[j + 1][0]], [Vector2(cap[0][1], cap[0][3]), Vector2(cap[j][1], cap[j][3]),
					Vector2(cap[j + 1][1], cap[j + 1][3])], [uv2x, uv2x, uv2x], code)
	return faces

## Pavement styles (owner, 15 Nov 2026: "add a more accurate pavement texture, add more than one to
## keep it fresh"): every pavement_strip*_albedo texture present as one Texture2DArray (the owner's
## first, then tools/make_pavement_textures.py's flags, block paving, tarmac, York stone).
static var _pave_arr: Texture2DArray = null
static var _pave_n := 0

## Photo paving layers (tools/make_paving_textures.py -> assets/textures/paving): 0-5 footway surfaces,
## 6-7 kerb materials, as two texture arrays (colour; normal x, y + roughness + AO) and their sizes.
static var _photo_alb: Texture2DArray = null
static var _photo_nr: Texture2DArray = null
static var _photo_tiles := PackedFloat32Array()
static var _photo_tried := false

static func _pave_photo(m: ShaderMaterial) -> void:
	if not _photo_tried:
		_photo_tried = true
		var dir := Settings.assets_dir().path_join("textures").path_join("paving")
		var px_dir := Settings.assets_dir().path_join("textures").path_join("paving_px" + SharedTextures.px_set())    # HD-2D: pixel-art paving (--px-set=32: paving_px32)
		if FileAccess.file_exists(px_dir.path_join("paving.json")):
			dir = px_dir
		var meta = null
		if FileAccess.file_exists(dir.path_join("paving.json")):
			meta = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("paving.json")))
		if typeof(meta) == TYPE_DICTIONARY and (meta.get("layers", []) as Array).size() == 8:
			var albs: Array[Image] = []
			var nrs: Array[Image] = []
			var tiles := PackedFloat32Array()
			for k in 8:
				var ia := Image.load_from_file(dir.path_join("surf_%d.%s" % [k, "png" if FileAccess.file_exists(dir.path_join("surf_%d.png" % k)) else "jpg"]))
				var inr := Image.load_from_file(dir.path_join("surf_%d_nr.png" % k))
				if ia == null or inr == null:
					break
				ia.convert(Image.FORMAT_RGBA8)
				inr.convert(Image.FORMAT_RGBA8)
				ia.generate_mipmaps()
				inr.generate_mipmaps()
				albs.append(ia)
				nrs.append(inr)
				tiles.append(float(meta["layers"][k]["tile"]))
			if albs.size() == 8:
				_photo_alb = Texture2DArray.new()
				_photo_alb.create_from_images(albs)
				_photo_nr = Texture2DArray.new()
				_photo_nr.create_from_images(nrs)
				_photo_tiles = tiles
	if _photo_alb != null:
		m.set_shader_parameter("pave_alb", _photo_alb)
		m.set_shader_parameter("pave_nr", _photo_nr)
		m.set_shader_parameter("pave_tile", _photo_tiles)
		m.set_shader_parameter("use_photo", true)

static func _pave_styles(m: ShaderMaterial, tex: SharedTextures) -> void:
	_pave_photo(m)
	if _pave_arr == null:
		var imgs: Array[Image] = []
		for nm in ["pavement_strip", "pavement_strip_1", "pavement_strip_2", "pavement_strip_3", "pavement_strip_4"]:
			if not tex.extra.has(nm):
				continue
			var img: Image = (tex.extra[nm] as Texture2D).get_image()
			if img == null:
				continue
			img = img.duplicate()
			if img.is_compressed():
				img.decompress()
			img.clear_mipmaps()
			img.convert(Image.FORMAT_RGBA8)
			if not imgs.is_empty() and img.get_size() != imgs[0].get_size():
				img.resize(imgs[0].get_width(), imgs[0].get_height(), Image.INTERPOLATE_LANCZOS)
			img.generate_mipmaps()
			imgs.append(img)
		if imgs.is_empty():
			return
		_pave_arr = Texture2DArray.new()
		_pave_arr.create_from_images(imgs)
		_pave_n = imgs.size()
	m.set_shader_parameter("strip_arr", _pave_arr)
	m.set_shader_parameter("strip_layers", _pave_n)
	m.set_shader_parameter("use_strip", true)

## One pavement style per built-up street (both sides alike), from a hash of where the street starts;
## a gap of more than 40 m without pavement starts a new street. With the photo layers a style is a
## code for pavement.gdshader: surface + 32 x granite kerb + 64 x concrete edging at the back. Short
## streets (villages) lean to tarmac and stone, towns to concrete flags; no two streets in a row alike.
const STYLE_CODES := {"tarmac": 0 + 64, "flags_grey": 1, "flags_pale": 2, "block_red": 3 + 64, "block_brown": 4 + 32 + 64,
	"stone": 5 + 32}
# HD-2D (R1 review, 29 Nov 2026: the red herringbone filled 15% of every suburb shot, where the reference street,
# 10.jpg, has big pale slabs): towns and villages get pale / grey concrete flags (and York stone or tarmac in
# villages); block paving only on the odd short stretch (under SHORT_STREET).
const STYLE_TOWN := [["flags_pale", 0.42], ["flags_grey", 0.42], ["tarmac", 0.16]]
const STYLE_VILLAGE := [["stone", 0.34], ["flags_pale", 0.26], ["flags_grey", 0.20], ["tarmac", 0.20]]
const STYLE_SHORT := [["flags_pale", 0.3], ["flags_grey", 0.25], ["block_red", 0.25], ["block_brown", 0.2]]
const VILLAGE_STREET := 450.0
const SHORT_STREET := 120.0

static func _street_styles(world: WorldData, pave: Dictionary) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(world.route_n)
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var streets: Array = []          # [first sample, last sample]
	var last_on := -1000
	for i in world.route_n:
		if (pave[-1.0] as PackedByteArray)[i] == 1 or (pave[1.0] as PackedByteArray)[i] == 1:
			if i - last_on > int(40.0 / world.spacing):
				streets.append([i, i])
			streets[-1][1] = i
			last_on = i
	var n := maxi(_pave_n, 1)
	var prev := -1
	var used: Array = []
	var counts := {}                 # style name -> streets given it so far
	for k in streets.size():
		var i0: int = streets[k][0]
		var h := fposmod(sin(float(i0) * 12.9898 + 4.1) * 43758.5453, 1.0)
		var code := int(h * n) % n
		if _photo_alb != null:
			var slen := float(int(streets[k][1]) - i0) * world.spacing
			var table: Array = STYLE_SHORT if slen < SHORT_STREET else (STYLE_VILLAGE if slen < VILLAGE_STREET else STYLE_TOWN)
			# Dealt out, not drawn: the style furthest behind its share comes next (weight / streets it
			# already has, jittered by the street's hash), never the same as the street before. A
			# plain weighted draw gave Demo Loop tarmac on five streets of nine and no blocks or stone.
			var pick := 0
			var best := -1.0
			for q in table.size():
				var nm: String = table[q][0]
				if int(STYLE_CODES[nm]) == prev:
					continue
				var jit := 0.8 + 0.4 * fposmod(sin(float(i0) * 7.13 + float(q) * 31.7) * 43758.5453, 1.0)
				var score := float(table[q][1]) * jit / float(int(counts.get(nm, 0)) + 1)
				if score > best:
					best = score
					pick = q
			counts[table[pick][0]] = int(counts.get(table[pick][0], 0)) + 1
			code = int(STYLE_CODES[table[pick][0]])
			used.append("km %.2f %s (%d m)" % [float(R[i0 * S + 7]) / 1000.0, table[pick][0], int(slen)])
		prev = code
		var i1: int = int(streets[k + 1][0]) if k + 1 < streets.size() else world.route_n
		for i in range(i0 if k > 0 else 0, i1):
			out[i] = code
	if not used.is_empty():
		print("Pavement styles: " + ", ".join(used))
	return out

## A pavement triangle (oriented by its normal like MeshLib._tri) with UV2.x = the verge width,
## UV2.y = the pavement style layer.
static func _ptri(st: SurfaceTool, n: Vector3, p: Array, uv: Array, vw: Array, layer := 0) -> void:
	var o := [0, 1, 2]
	if ((p[1] as Vector3) - (p[0] as Vector3)).cross((p[2] as Vector3) - (p[0] as Vector3)).dot(n) > 0.0:
		o = [0, 2, 1]
	for k in o:
		st.set_normal(n)
		st.set_uv(uv[k])
		st.set_uv2(Vector2(float(vw[k]), float(layer)))
		st.add_vertex(p[k])

## Main-road markings at junctions, one texel per route sample: R/G = no edge line on the
## left/right (across a side road's mouth), B = hazard (long-dash) centre line, A = a crossing's
## controlled area (street_xings.gd: zig-zags replace the edge and centre lines).
func _junction_marks(world: WorldData, mat: ShaderMaterial) -> void:
	var marks := world.junction_marks
	var ctrl: Array = []
	var xp: Dictionary = preload("res://scripts/street_xings.gd").plan(world)
	for c in xp["crossings"]:
		ctrl.append(c["ctrl"])
	# Inside a signal junction, between its stop lines, no centre or edge lines (UK practice; and a
	# centre line curving through a crossroads where the route turns looked like a plain bend).
	for g in xp["signals"]:
		var sg: float = g["s"]
		ctrl.append([sg - float(g.get("d0", g["d"])) + 0.3, sg + float(g.get("d1", g["d"])) - 0.3])
	# Through every roundabout and mini-roundabout - the approaches, the ring, the exits - no route
	# centre or edge lines carry through (nobody has priority; segment_signs.gd paints equal markings).
	for rg in world.rings():
		for ps in rg["passes"]:
			var a0 := minf(float(ps["a"]), float(ps["s0"]) - 2.0)
			var b0 := maxf(float(ps["b"]), float(ps["s1"]) + 2.0)
			ctrl.append([a0, b0])
	var n := world.route_n
	if n < 2:
		return
	var w := mini(n, 4096)
	var h := int(ceil(float(n) / w))
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for ch in [["left", 0], ["right", 1], ["hazard", 2]]:
		for rr in marks.get(ch[0], []):
			var i0 := maxi(0, int(floor(float(rr[0]) / world.spacing)))
			var i1 := mini(n - 1, int(ceil(float(rr[1]) / world.spacing)))
			for i in range(i0, i1 + 1):
				var c := img.get_pixel(i % w, i / w)
				match int(ch[1]):
					0: c.r = 1.0
					1: c.g = 1.0
					_: c.b = 1.0
				img.set_pixel(i % w, i / w, c)
	for rr in ctrl:
		for i in range(maxi(0, int(floor(float(rr[0]) / world.spacing))), mini(n - 1, int(ceil(float(rr[1]) / world.spacing))) + 1):
			var c := img.get_pixel(i % w, i / w)
			c.a = 1.0
			img.set_pixel(i % w, i / w, c)
	mat.set_shader_parameter("marks_tex", ImageTexture.create_from_image(img))
	# The edge-line breaks again, to the metre (edge_tex): the per-sample flags above end the line up
	# to 2.5 m before a mouth's corner and start it up to 4.5 m after. The builder's range has 0.5 m
	# to spare at each end (junctions.py mouth_s); the line runs right up to the corners.
	var eimg := Image.create(w, h, false, Image.FORMAT_RGBA8)
	eimg.fill(Color(1, 0, 1, 0))
	for ch in [["left", 0], ["right", 1]]:
		for rr in marks.get(ch[0], []):
			var e0 := float(rr[0]) + EDGE_TRIM
			var e1 := float(rr[1]) - EDGE_TRIM
			if e1 <= e0:
				continue
			for i in range(maxi(0, int(floor(e0 / world.spacing))), mini(n - 1, int(floor(e1 / world.spacing))) + 1):
				var fa := clampf(e0 / world.spacing - i, 0.0, 1.0)
				var fb := clampf(e1 / world.spacing - i, 0.0, 1.0)
				var c := eimg.get_pixel(i % w, i / w)
				if int(ch[1]) == 0:
					c.r = minf(c.r, fa)
					c.g = maxf(c.g, fb)
				else:
					c.b = minf(c.b, fa)
					c.a = maxf(c.a, fb)
				eimg.set_pixel(i % w, i / w, c)
	mat.set_shader_parameter("edge_tex", ImageTexture.create_from_image(eimg))
	mat.set_shader_parameter("use_edge_tex", true)
	# Per-sample road class (ROAD_LANE..ROAD_MAIN_A encoded as 0..1) so markings match road hierarchy.
	var cimg := Image.create(w, h, false, Image.FORMAT_R8)
	for i in n:
		var rc := float(world.road_class_at(float(i) * world.spacing)) / 4.0
		cimg.set_pixel(i % w, i / w, Color(rc, 0.0, 0.0, 1.0))
	mat.set_shader_parameter("class_tex", ImageTexture.create_from_image(cimg))
	mat.set_shader_parameter("use_class_tex", true)
	mat.set_shader_parameter("marks_w", w)
	mat.set_shader_parameter("spacing", world.spacing)

## Seasonal road surface (owner, 15 Nov 2026: "in autumn i want leaves on the road when in wooded areas
## ... i want wet road with puddles and standing water in winter"). One texel per route sample, laid
## out like marks_tex: R / G = woods on the left / right (WorldData FOREST zone, eased over ~30 m, each
## side taking half the other's: leaves blow across), B = how readily water stands there (a dip in the
## road's profile, deeper and flatter = more), A = a town street (kerbs: water stands in the gutter).
## road.gdshader reads it with the global `season` (leaves Sept-Dec, wet from late autumn to winter).
func _season_data(world: WorldData, mat: ShaderMaterial, tex: SharedTextures) -> void:
	if tex.extra.has("road_leaves"):
		mat.set_shader_parameter("leaf_tex", tex.extra["road_leaves"])
		mat.set_shader_parameter("use_leaf_tex", true)
	var n := world.route_n
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var wl := PackedFloat32Array()
	var wr := PackedFloat32Array()
	var town := PackedFloat32Array()
	var ys := PackedFloat32Array()
	wl.resize(n)
	wr.resize(n)
	town.resize(n)
	ys.resize(n)
	for i in n:
		var s: float = R[i * S + 7]
		wl[i] = 1.0 if world.zone_at(s, -1.0) == WorldData.ZONE_FOREST else 0.0
		wr[i] = 1.0 if world.zone_at(s, 1.0) == WorldData.ZONE_FOREST else 0.0
		town[i] = 1.0 if world.zone_at(s, -1.0) == WorldData.ZONE_TOWN or world.zone_at(s, 1.0) == WorldData.ZONE_TOWN else 0.0
		ys[i] = R[i * S + 1]
	var k_ease := int(15.0 / world.spacing)
	wl = _box_smooth(_box_smooth(wl, k_ease), k_ease)
	wr = _box_smooth(_box_smooth(wr, k_ease), k_ease)
	var mean := _box_smooth(ys, int(25.0 / world.spacing))
	var w := mini(n, 4096)
	var h := int(ceil(float(n) / w))
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for i in n:
		var dip := clampf((mean[i] - ys[i]) / 0.5, 0.0, 1.0)            # 0.5 m below its surroundings = full
		var flat := 1.0 - clampf(absf(float(R[i * S + 3])) / 0.04, 0.0, 1.0)   # water runs off a slope
		var water := clampf(dip * 0.8 + flat * 0.25, 0.0, 1.0)
		img.set_pixel(i % w, i / w, Color(maxf(wl[i], wr[i] * 0.5), maxf(wr[i], wl[i] * 0.5), water, town[i]))
	mat.set_shader_parameter("season_tex", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("season_w", w)

## Road surfaces (owner, 3 Dec 2026: "add in a lot more road textures.. new tarmac, gravelly tarmac, dirt gravel
## for narrow countryside lanes, roads with gravel at edges, roads that have signs of previous road works").
## The route is cut into stretches of SURF_LEN 1.5-3.5 km and each is dealt a surface by SURF_WEIGHTS for that
## kind of road (town / two-lane road / lane / single track), never the same twice running. A change of road kind
## only ends a stretch when its surface does not belong on the new kind (weight 0, e.g. a dirt lane reaching a
## town); runs of one kind under 150 m count as the kind before them. Owner, 5 Dec 2026: "Less change in road
## surface" (it was 280-850 m and a new surface at every change of road kind: ~25 changes on Demo Loop).
## Junction boxes and roundabouts take the stretch's surface when it is one that suits a plain plate of tarmac
## (worn, new, gravelly, old faded: `_plate_style`); in a dirt-lane, gravel-edged or road-works stretch they and the
## road 12 m either side are worn tarmac as before. (Until 5 Dec 2026 they were always worn: a worn patch at every
## junction, 26 of the 31 changes left on Demo Loop.)
## One texel per route sample: R = surface, G = 1 on a stretch's first sample (the joint across the road),
## B = a random number per stretch. Tiles: tools/make_road_pixel_art.py. Looks only: the riding is unchanged.
## --road-style=N puts one surface on the whole route (test pictures).
const SURF_NAMES := ["worn", "new", "gravelly", "dirt and gravel", "gravel edges", "old road works", "old faded"]
const SURF_WEIGHTS := [
	[44, 20, 0, 0, 0, 16, 20],       # town street
	[42, 18, 10, 0, 8, 10, 12],      # two-lane road (half width >= 3 m)
	[30, 8, 24, 4, 14, 6, 14],       # lane (2.4 - 3 m)
	[14, 3, 26, 28, 20, 2, 7]]       # single track
const SURF_LEN := Vector2(1500.0, 3500.0)
static var _road_arr: Texture2DArray = null
static var _road_tried := false
var _surf := PackedByteArray()      # the surface per route sample, as drawn (empty without the tiles)

## The surface a junction box / roundabout plate shows inside a stretch of surface st (see above).
static func _plate_style(st: int) -> int:
	return st if st == 1 or st == 2 or st == 6 else 0

## The plate surface at route distance s (0 = worn when there are no styles).
func _plate_at(s: float, spacing: float) -> float:
	if _surf.is_empty():
		return 0.0
	return float(_plate_style(_surf[clampi(int(s / spacing), 0, _surf.size() - 1)]))

func _surface_styles(world: WorldData, mat: ShaderMaterial) -> void:
	if not _road_tried:
		_road_tried = true
		var dir := Settings.assets_dir().path_join("textures_px" + SharedTextures.px_set()).path_join("road")
		var imgs: Array[Image] = []
		for k in 8:
			var p := dir.path_join("road_%d.png" % k)
			if not FileAccess.file_exists(p):
				break
			var im := Image.load_from_file(p)
			if im == null or im.is_empty():
				break
			im.convert(Image.FORMAT_RGBA8)
			im.generate_mipmaps()
			imgs.append(im)
		if imgs.size() == 8:
			_road_arr = Texture2DArray.new()
			_road_arr.create_from_images(imgs)
	if _road_arr == null:
		return
	var n := world.route_n
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var forced := -1
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--road-style="):
			forced = mini(int(a.get_slice("=", 1)), SURF_NAMES.size() - 1)     # (negative = the normal mix)
	var cat := PackedByteArray()
	cat.resize(n)
	for i in n:
		var s: float = R[i * S + 7]
		var hw: float = R[i * S + 4]
		if world.zone_at(s, -1.0) == WorldData.ZONE_TOWN or world.zone_at(s, 1.0) == WorldData.ZONE_TOWN:
			cat[i] = 0
		else:
			cat[i] = 1 if hw >= 3.0 else (2 if hw >= 2.4 else 3)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([n, R[0], R[2], world.name])
	var style := PackedByteArray()
	var rnd := PackedFloat32Array()
	style.resize(n)
	rnd.resize(n)
	var metres := PackedFloat32Array()
	metres.resize(SURF_NAMES.size())
	var min_n := int(150.0 / world.spacing)
	var r0 := 0
	while r0 < n:      # a run of one road kind under 150 m takes the kind before it (a short narrowing is no new road)
		var r1 := r0 + 1
		while r1 < n and cat[r1] == cat[r0]:
			r1 += 1
		if r1 - r0 < min_n and r0 > 0:
			for i in range(r0, r1):
				cat[i] = cat[r0 - 1]
		r0 = r1
	var i0 := 0
	var last := -1
	while i0 < n:
		var c := cat[i0]
		var w: Array = SURF_WEIGHTS[c]
		var total := 0
		for k in w.size():
			total += int(w[k]) if k != last else 0
		var pick := rng.randi_range(0, maxi(total - 1, 0))
		var st := 0
		for k in w.size():
			if k == last:
				continue
			pick -= int(w[k])
			if pick < 0:
				st = k
				break
		if forced >= 0:
			st = forced
		var end := mini(n, i0 + int(rng.randf_range(SURF_LEN.x, SURF_LEN.y) / world.spacing))
		var j := i0 + 1
		while j < end and (forced >= 0 or int(SURF_WEIGHTS[cat[j]][st]) > 0):
			j += 1
		var r := rng.randf()
		for i in range(i0, j):
			style[i] = st
			rnd[i] = r
		last = st
		i0 = j
	if forced < 0:
		for b in world.junction_boxes:
			var keep := float(b.get("r", 12.0)) + 12.0
			for i in range(maxi(0, int((float(b.get("s", 0.0)) - keep) / world.spacing)), mini(n, int((float(b.get("s", 0.0)) + keep) / world.spacing) + 1)):
				style[i] = _plate_style(style[i])
		for t in world.turnarounds:
			for i in range(maxi(0, int((float(t["s0"]) - 10.0) / world.spacing)), mini(n, int((float(t["s1"]) + 10.0) / world.spacing) + 1)):
				style[i] = _plate_style(style[i])
		# A mapped roundabout wears ONE surface, lanes in and out included (9 Dec 2026): on an out-and-back route its
		# two passes are separate lanes side by side, and each wore its own stretch's surface, so where one lane's
		# ribbon lay over the other there were patches with straight edges (New file 1 km 0.56 / 1.02 / 3.25).
		for rb in world.roundabouts:
			var rps: Array = rb.get("passes", [])
			if rps.is_empty():
				continue
			var q0: Array = rps[0]
			var im := clampi(int((float(q0[0]) + float(q0[1])) * 0.5 / world.spacing), 0, n - 1)
			var st_r := _plate_style(style[im])
			var rn_r := rnd[im]
			for q in rps:
				for i in range(maxi(0, int((float(q[2]) - 10.0) / world.spacing)), mini(n, int((float(q[3]) + 10.0) / world.spacing) + 1)):
					style[i] = st_r
					rnd[i] = rn_r
		# A journey section: one surface for 60 m either side of each cut, the same in both sections (picked from the
		# cut's place on the journey), so the tarmac doesn't change where the next section's road takes over.
		for cut: float in [world.own_lo, world.own_hi]:
			if not is_finite(cut):
				continue
			var ic := clampi(roundi(cut / world.spacing), 0, n - 1)
			var wc: Array = SURF_WEIGHTS[cat[ic]]
			var hc := absi(hash([str(world.journey.get("id", "")), roundi(world.journey_d(cut) / 10.0)]))
			var tc := 0
			for k in wc.size():
				tc += int(wc[k])
			var pc := hc % maxi(tc, 1)
			var stc := 0
			for k in wc.size():
				pc -= int(wc[k])
				if pc < 0:
					stc = k
					break
			for i in range(maxi(0, ic - 30), mini(n, ic + 31)):
				style[i] = stc
				rnd[i] = float(hc % 1000) / 1000.0
	_surf = style
	# which stretches of street carry double yellows (road.gdshader: style B < 0.55), for street_xings.gd's boxes
	var yel := PackedByteArray()
	yel.resize(n)
	for i in n:
		yel[i] = 1 if rnd[i] < 0.55 else 0
	world.set_meta("street_yellows", yel)
	var w2 := mini(n, 4096)
	var img := Image.create(w2, int(ceil(float(n) / w2)), false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 1))
	for i in n:
		metres[style[i]] += world.spacing
		img.set_pixel(i % w2, i / w2, Color(float(style[i]) / 255.0, 1.0 if i > 0 and style[i] != style[i - 1] else 0.0, rnd[i], 1.0))
	mat.set_shader_parameter("road_arr", _road_arr)
	mat.set_shader_parameter("use_road_arr", true)
	mat.set_shader_parameter("style_tex", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("style_w", w2)
	var said := PackedStringArray()
	for k in SURF_NAMES.size():
		if metres[k] > 0.0:
			said.append("%s %.1f km" % [SURF_NAMES[k], metres[k] / 1000.0])
	print("Road surfaces: " + ", ".join(said))
	var runs := PackedStringArray()
	var a0 := 0
	for i in range(1, n + 1):
		if i == n or style[i] != style[a0]:
			runs.append("%d %.2f %.2f" % [style[a0], a0 * world.spacing / 1000.0, i * world.spacing / 1000.0])
			a0 = i
	print("Road surface stretches (surface, from km, to km): %s (%d changes)" % [", ".join(runs), runs.size() - 1])


## Road edges (owner, 3 Dec 2026: "still looks too perfect, i want nice smooth sections but also sections where
## it might be rough or mud/gravel before grass"). Each SIDE of the road is cut into stretches of 150-450 m (60-260
## until 5 Dec 2026, owner: "Less change in road surface") and
## dealt an edge: 0 neat (a clean straight edge, grass right up to it), 1 rough (the tarmac broken back, a ragged
## lip of bare earth, grass leaning over it and missing in places), 2 mud (a band of dark mud 0.5-1.3 m wide
## before the grass, smeared onto the tarmac), 3 gravel (a 0.35-1 m shoulder of loose stone). Towns, footways,
## junction boxes and roundabouts are always neat. The band's width wanders along the road and eases to nothing
## at a stretch's ends. road.gdshader draws it (edge_tex2: R / B = kind left / right, G / A = width / 2 m);
## hd_grass.gd asks edge_band() and plants nothing in the band. --edge-style=N: one kind everywhere (tests).
const EDGE_NAMES := ["neat", "rough", "mud", "gravel"]
## (kind, band width in metres) of the road's edge at route distance s on side sd (-1 left, +1 right). Kept per
## world (meta "edge_band" = [[kind left, right], [width left, right], spacing]): a journey has two loaded at once.
static func edge_band(world: WorldData, s: float, sd: float) -> Vector2:
	var eb = world.get_meta("edge_band", null)
	if eb == null:
		return Vector2.ZERO
	var side := 0 if sd < 0.0 else 1
	var k: PackedByteArray = (eb[0] as Array)[side]
	if k.is_empty():
		return Vector2.ZERO
	var i := posmod(int(s / float(eb[2])), k.size())
	return Vector2(k[i], ((eb[1] as Array)[side] as PackedFloat32Array)[i])

func _edge_styles(world: WorldData, mat: ShaderMaterial) -> void:
	var n := world.route_n
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var forced := -1
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--edge-style="):
			forced = mini(int(a.get_slice("=", 1)), EDGE_NAMES.size() - 1)
	var metres := PackedFloat32Array()
	metres.resize(EDGE_NAMES.size())
	var _edge_kind: Array = [PackedByteArray(), PackedByteArray()]
	var _edge_w: Array = [PackedFloat32Array(), PackedFloat32Array()]
	for side in 2:
		var sdv := -1.0 if side == 0 else 1.0
		var kind := PackedByteArray()
		var wd := PackedFloat32Array()
		kind.resize(n)
		wd.resize(n)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([n, R[0], R[2], world.name, side, "edge"])
		var i0 := 0
		var last := -1
		while i0 < n:
			var j := mini(n, i0 + maxi(4, int(rng.randf_range(150.0, 450.0) / world.spacing)))
			var hw: float = R[((i0 + j) / 2) * S + 4]
			var w: Array = [40, 25, 15, 20] if hw >= 3.0 else [25, 30, 22, 23]
			var total := 0
			for k in w.size():
				total += int(w[k]) if k != last else 0
			var pick := rng.randi_range(0, total - 1)
			var st := 0
			for k in w.size():
				if k == last:
					continue
				pick -= int(w[k])
				if pick < 0:
					st = k
					break
			if forced >= 0:
				st = forced
			var bw := 0.0
			if st == 1:
				bw = 0.3
			elif st == 2:
				bw = rng.randf_range(0.5, 1.3)
			elif st == 3:
				bw = rng.randf_range(0.35, 1.0)
			var ph := rng.randf() * TAU
			for i in range(i0, j):
				var s := float(i) * world.spacing
				kind[i] = st
				wd[i] = maxf(bw * (0.75 + 0.3 * sin(s * 0.21 + ph) + 0.2 * sin(s * 0.57 + ph * 2.3)), 0.0) \
					* minf(1.0, float(mini(i - i0, j - 1 - i)) * world.spacing / 6.0)
			last = st
			i0 = j
		for i in n:
			var s: float = R[i * S + 7]
			if world.zone_at(s, sdv) == WorldData.ZONE_TOWN or world.pavement_at(s, sdv):
				kind[i] = 0
				wd[i] = 0.0
		for b in world.junction_boxes:
			var keep := float(b.get("r", 12.0)) + 8.0
			for i in range(maxi(0, int((float(b.get("s", 0.0)) - keep) / world.spacing)), mini(n, int((float(b.get("s", 0.0)) + keep) / world.spacing) + 1)):
				kind[i] = 0
				wd[i] = 0.0
		for t in world.turnarounds:
			for i in range(maxi(0, int((float(t["s0"]) - 10.0) / world.spacing)), mini(n, int((float(t["s1"]) + 10.0) / world.spacing) + 1)):
				kind[i] = 0
				wd[i] = 0.0
		# neat edges on a mapped roundabout's lanes too: they lie beside and over each other, and a ragged edge or
		# its earth lip showed on the other lane's tarmac
		for rb in world.roundabouts:
			for q in rb.get("passes", []):
				for i in range(maxi(0, int((float(q[2]) - 10.0) / world.spacing)), mini(n, int((float(q[3]) + 10.0) / world.spacing) + 1)):
					kind[i] = 0
					wd[i] = 0.0
		# a journey section: neat for 40 m either side of its cuts, where the next section's own (differently
		# drawn) edges take over, so the two always meet the same
		for cut: float in [world.own_lo, world.own_hi]:
			if is_finite(cut):
				for i in range(maxi(0, int((cut - 40.0) / world.spacing)), mini(n, int((cut + 40.0) / world.spacing) + 1)):
					kind[i] = 0
					wd[i] = 0.0
		for i in n:
			metres[kind[i]] += world.spacing * 0.5
		_edge_kind[side] = kind
		_edge_w[side] = wd
	world.set_meta("edge_band", [_edge_kind, _edge_w, world.spacing])
	var w2 := mini(n, 4096)
	var img := Image.create(w2, int(ceil(float(n) / w2)), false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var kl: PackedByteArray = _edge_kind[0]
	var kr: PackedByteArray = _edge_kind[1]
	var wl: PackedFloat32Array = _edge_w[0]
	var wr: PackedFloat32Array = _edge_w[1]
	for i in n:
		img.set_pixel(i % w2, i / w2, Color(float(kl[i]) / 255.0, clampf(wl[i] / 2.0, 0.0, 1.0), float(kr[i]) / 255.0, clampf(wr[i] / 2.0, 0.0, 1.0)))
	mat.set_shader_parameter("edge_tex2", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("edge_w2", w2)
	var said := PackedStringArray()
	for k in EDGE_NAMES.size():
		said.append("%s %.1f km" % [EDGE_NAMES[k], metres[k] / 1000.0])
	print("Road edges (both sides averaged): " + ", ".join(said))

## Running mean over +-k samples.
static func _box_smooth(a: PackedFloat32Array, k: int) -> PackedFloat32Array:
	var n := a.size()
	var out := PackedFloat32Array()
	out.resize(n)
	var acc := 0.0
	var cnt := 0
	for i in range(0, mini(k, n - 1) + 1):
		acc += a[i]
		cnt += 1
	for i in n:
		out[i] = acc / cnt
		var add := i + k + 1
		var rem := i - k
		if add < n:
			acc += a[add]
			cnt += 1
		if rem >= 0:
			acc -= a[rem]
			cnt -= 1
	return out

## Grid mesh for one side-road arm: rows x cols vertices of [x, y, z, u, w, dm, um, skirt].
func _arm_mesh(world: WorldData, arm: Dictionary) -> ArrayMesh:
	var V := world.junction_verts
	var stride := world.junction_stride
	var cols := world.junction_cols
	var rows := int(arm["rows"])
	var o := int(arm["offset"])
	if rows < 2 or (o + rows * cols) * stride > V.size():
		return null
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var colors := PackedColorArray()
	for k in rows * cols:
		var b := (o + k) * stride
		verts.append(Vector3(V[b], V[b + 1], V[b + 2]))
		uvs.append(Vector2(V[b + 3], V[b + 4]))
		uv2s.append(Vector2(V[b + 5], V[b + 6]))
		colors.append(Color(V[b + 7], 0.0, 0.0, 1.0))
		normals.append(Vector3.UP)
	var idx := PackedInt32Array()
	for r in rows - 1:
		for c in cols - 1:
			var p0 := r * cols + c
			for tri in [[p0, p0 + cols, p0 + 1], [p0 + 1, p0 + cols, p0 + cols + 1]]:
				var a: int = tri[0]
				var b2: int = tri[1]
				var c2: int = tri[2]
				# Clockwise seen from above (Godot's front faces).
				if (verts[b2] - verts[a]).cross(verts[c2] - verts[a]).y > 0.0:
					idx.append_array([a, c2, b2])
				else:
					idx.append_array([a, b2, c2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## ------------------------------------------------------------------ country banks (HD-2D)
## Owner, 30 Nov 2026: "in urban and suburban i dont mind the keep the side of the roads flat for houses, but when in
## countryside, if the road drops off or up steep after road, then dont try and render a flat section". The builder
## keeps the ground at road level ~4 m beyond the edge (road ceiling: hw + 0.5 m + half a texel, then the 3 x 3
## minimum; then compose_heights' smoothstep bank starts with no slope), so a hillside rising beside the road showed
## a flat strip and then a wall of ground. Where the country ground RISES steeply and nothing stands on the strip
## (no wall, hedge or fence piece within ~3 m of the edge: those stand on the builder's level ground, and a bank
## over it would bury their feet), the ribbon's outer verge columns become a grass bank: from a 0.5 m shoulder
## straight up to the real hillside at `dm` (1 m past where the ground first stands BANK_RISE above the road),
## then tucked under it. Never in towns, on pavements / footways, bridges, roundabouts, turning loops, second
## passes, near side roads or junction boxes. A falling hillside cannot be fixed here (the ribbon can't cover
## ground that is above it): that ledge is the builder's (see the HW_slope notes). --flat-verges = off.
static var flat_verges := false
const BANK_RISE := 0.45        # m above the road: where the hillside starts
const BANK_MIN_TOP := 0.8      # m: a bank lower than this is not worth it
const BANK_NEAR := 0.3         # m: the ground at +1.5 m must be within this of the road (a shelf is there)
const BANK_EASE := 4           # samples (~8 m) of easing in / out along the road

static func _gh(world: WorldData, x: float, z: float) -> float:
	var ij := Vector2i(int(floor(x / world.tile_size)), int(floor(z / world.tile_size)))
	if world.tile_exists(ij):
		world.load_tile_heights(ij)
	return world.height_at(x, z)

## 1.5 m grid cells (Vector2i -> true) holding a rural boundary piece (wall / hedge / fence / wire) from the tiles'
## .inst files (instance origin: columns 3 and 11, tile-local).
static func _boundary_cells(world: WorldData) -> Dictionary:
	var out := {}
	const NAMES := ["wall", "hedge", "fence_rail", "wire_fence", "field_gate", "gatepost", "gatepost_wood", "stile"]
	for ij in world.hi_tiles.keys():
		var t: Vector2i = ij
		var bytes := FileAccess.get_file_as_bytes(world.tile_path(t, ".inst"))
		if bytes.size() < 4:
			continue
		var raw := bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_DEFLATE)
		if raw.size() < 4:
			continue
		var nt := raw.decode_u32(0)
		var o := 4
		var ox := t.x * world.tile_size
		var oz := t.y * world.tile_size
		for _k in nt:
			var ln := raw.decode_u8(o)
			o += 1
			var nm := raw.slice(o, o + ln).get_string_from_utf8()
			o += ln
			var cnt := raw.decode_u32(o)
			var st := raw.decode_u32(o + 4)
			o += 8 + 16
			if NAMES.has(nm):
				for r in cnt:
					var b := o + r * st * 4
					var x := raw.decode_float(b + 12) + ox
					var z := raw.decode_float(b + 44) + oz
					out[Vector2i(int(floor(x / 1.5)), int(floor(z / 1.5)))] = true
			o += cnt * st * 4
	return out

static func _has_boundary(cells: Dictionary, p: Vector3) -> bool:
	var c := Vector2i(int(floor(p.x / 1.5)), int(floor(p.z / 1.5)))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			if cells.has(c + Vector2i(dx, dz)):
				return true
	return false

## world meta "verge_bank": {k, dm, top, tuck} per route sample and side (index i * 2 + (0 left, 1 right)); heights
## relative to the route's centre-line height, distances beyond the half width.
static func _banks(world: WorldData) -> void:
	if world.has_meta("verge_bank"):
		return
	if flat_verges:
		world.set_meta("verge_bank_log", "off (--flat-verges)")
		return
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var n := world.route_n
	var cells := _boundary_cells(world)
	var raw := PackedFloat32Array()
	var dm := PackedFloat32Array()
	var top := PackedFloat32Array()
	var tuck := PackedFloat32Array()
	raw.resize(n * 2)
	dm.resize(n * 2)
	top.resize(n * 2)
	tuck.resize(n * 2)
	var walled := 0
	for i in n:
		var s: float = R[i * S + 7]
		if R[i * S + 6] > 0.5 or world.on_bridge(s) or world.bridge_weight(s, 8.0) > 0.0 or world.in_turnaround(s, 12.0) \
				or world.in_flare(s) or (not world.roundabouts.is_empty() and world.in_roundabout_stretch(s)):
			continue
		var ip := world._ridx(i - 2)
		var inx := world._ridx(i + 2)
		var fwd := Vector2(R[inx * S] - R[ip * S], R[inx * S + 2] - R[ip * S + 2]).normalized()
		var right := Vector3(-fwd.y, 0, fwd.x)
		var fw3 := Vector3(fwd.x, 0, fwd.y)
		var centre := Vector3(R[i * S], R[i * S + 1], R[i * S + 2])
		var hw: float = R[i * S + 4]
		var arms: Array = []
		for side in [-1.0, 1.0]:
			var sd: float = side
			var bi := i * 2 + (1 if sd > 0.0 else 0)
			var zone := world.zone_at(s, sd)
			if zone == WorldData.ZONE_TOWN or world.pavement_at(s, sd):
				continue
			var r := func(e: float) -> float:
				var q := centre + right * sd * (hw + e)
				return _gh(world, q.x, q.z) - centre.y
			if r.call(1.5) > BANK_NEAR:
				continue
			var e0 := -1.0
			for e in [3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0]:
				if r.call(e) > BANK_RISE:
					e0 = e
					break
			if e0 < 0.0:
				continue
			var d := minf(e0 + 1.0, 10.0)
			var t: float = r.call(d)
			if t < BANK_MIN_TOP:
				continue
			# the ground between must lie under the bank's line (a shelf, not a bump)
			var ok := true
			for e in [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0]:
				if e >= d:
					break
				if r.call(e) > lerpf(-0.02, t, (e - 0.5) / (d - 0.5)) + 0.15:
					ok = false
					break
			if not ok:
				continue
			if _has_boundary(cells, centre + right * sd * (hw + 2.4)) or _has_boundary(cells, centre + right * sd * (hw + 3.6)):
				walled += 1
				continue
			if arms.is_empty():
				arms = world.arms_between(s - 10.0, s + 10.0)
			var hit := false
			for e in [0.6, d * 0.5, d, d + 0.8]:
				for a in [-6.0, 0.0, 6.0]:
					var q: Vector3 = centre + right * sd * (hw + e) + fw3 * a
					if world.in_box(q.x, q.z, 1.0) or (not arms.is_empty() and world.on_arms(arms, q.x, q.z)):
						hit = true
			if hit:
				continue
			raw[bi] = 1.0
			dm[bi] = d
			top[bi] = t + 0.05
			tuck[bi] = r.call(d + 0.7) - 0.3
	# Along the road: drop runs shorter than 3 samples, ease in / out over BANK_EASE samples, smooth dm / top / tuck.
	var k := PackedFloat32Array()
	k.resize(n * 2)
	var count := 0
	for sd in 2:
		for i in n:
			var bi := i * 2 + sd
			if raw[bi] <= 0.0:
				continue
			var run := 0
			for j in range(-2, 3):
				var ii := clampi(i + j, 0, n - 1)
				if raw[ii * 2 + sd] > 0.0:
					run += 1
			if run < 3:
				raw[bi] = 0.0
		for i in n:
			var bi := i * 2 + sd
			if raw[bi] <= 0.0:
				continue
			count += 1
			# eased by the distance (in samples) to the nearest sample without a bank
			var gap := BANK_EASE + 1
			for j in range(1, BANK_EASE + 1):
				var a := clampi(i - j, 0, n - 1)
				var b := clampi(i + j, 0, n - 1)
				if raw[a * 2 + sd] <= 0.0 or raw[b * 2 + sd] <= 0.0:
					gap = j
					break
			k[bi] = smoothstep(0.0, float(BANK_EASE + 1), float(gap))
			var sm := Vector3.ZERO
			var w := 0.0
			for j in range(-3, 4):
				var ii := clampi(i + j, 0, n - 1)
				if raw[ii * 2 + sd] > 0.0:
					sm += Vector3(dm[ii * 2 + sd], top[ii * 2 + sd], tuck[ii * 2 + sd])
					w += 1.0
			sm /= w
			dm[bi] = sm.x
			top[bi] = sm.y
			tuck[bi] = minf(sm.z, sm.y - 0.15)
	# smoothing used the raw arrays as it went; good enough for a 7-sample mean of neighbours
	world.set_meta("verge_bank", {"k": k, "dm": dm, "top": top, "tuck": tuck})
	world.set_meta("verge_bank_log", "%d of %d side samples (%.0f m), %d steep ones left behind a wall / hedge / fence" % [
		count, n * 2, count * world.spacing, walled])

## Country roadsides that fall away (owner, 30 Nov 2026: no flat section where the road drops off; the builder's
## ground now falls from 0.3 m past the edge, terrain.py RURAL_EDGE): the ribbon's outer verge columns (0.86, 1.5,
## 2.3 m) fold down onto the real ground instead of standing proud of it. Only where the ground 4 m out lies
## FALL_DROP below the ground 0.5 m out (worlds built before keep their level 4 m and are untouched), never in towns,
## on pavements, bridges, roundabouts, second passes or where a grass bank (_banks) is drawn. Same rule as the main
## game's road.gd _falls / _fall_drop.
const FALL_DROP := 0.5     # m: ground at +4 m this much under the ground at +0.5 m = a falling side
const FALL_GAP := 0.12     # m: a column only moves when the ground under it is this much lower
const FALL_E := [0.86, 1.5, 2.3]
const FALL_FLAT := [-0.0275, -0.04, -0.32]

## world meta "verge_fall": per route sample and side ((i * 2 + (0 left, 1 right)) * 3 + column) the height offset
## of the 0.86 / 1.5 / 2.3 m columns relative to the centre line, NAN where the verge is drawn as usual.
static func _falls_all(world: WorldData) -> void:
	if world.has_meta("verge_fall"):
		return
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var n := world.route_n
	var out := PackedFloat32Array()
	out.resize(n * 6)
	out.fill(NAN)
	var bank: Dictionary = world.get_meta("verge_bank") if world.has_meta("verge_bank") else {}
	var bk: PackedFloat32Array = bank.get("k", PackedFloat32Array())
	var count := 0
	for i in n:
		var s: float = R[i * S + 7]
		if R[i * S + 6] > 0.5 or world.bridge_weight(s) > 0.0 \
				or (not world.roundabouts.is_empty() and world.in_roundabout_stretch(s)):
			continue
		var ip := world._ridx(i - 2)
		var inx := world._ridx(i + 2)
		var fwd := Vector2(R[inx * S] - R[ip * S], R[inx * S + 2] - R[ip * S + 2]).normalized()
		var right := Vector3(-fwd.y, 0, fwd.x)
		var centre := Vector3(R[i * S], R[i * S + 1], R[i * S + 2])
		var hw: float = R[i * S + 4]
		for side in [-1.0, 1.0]:
			var sd: float = side
			var bi := i * 2 + (1 if sd > 0.0 else 0)
			if not bk.is_empty() and bk[bi] > 0.0:
				continue
			if world.zone_at(s, sd) == WorldData.ZONE_TOWN or world.pavement_at(s, sd):
				continue
			var q0 := centre + right * sd * (hw + 0.5)
			var q1 := centre + right * sd * (hw + 4.0)
			if _gh(world, q1.x, q1.z) >= _gh(world, q0.x, q0.z) - FALL_DROP:
				continue
			count += 1
			for k in 3:
				var q := centre + right * sd * (hw + float(FALL_E[k]))
				var g := _gh(world, q.x, q.z) - centre.y
				var dr: float = FALL_FLAT[k]
				# the 0.86 m column stays on the flat verge (as the main game, which has no such column): folding
				# from 0.22 m drew a wide dark slope of verge texture along the edge
				if k > 0 and g < dr - FALL_GAP:
					dr = g - 0.12 if k == 2 else g + 0.03
				out[bi * 3 + k] = dr
	world.set_meta("verge_fall", out)
	world.set_meta("verge_fall_log", "%d of %d side samples" % [count, n * 2])

## The ribbon's verge height at e metres beyond the edge (relative to the centre-line height), as _chunk draws it:
## hd_grass stands its cards on it. Beyond the ribbon's outer (tucked) column there is no ribbon: VERGE_NONE, so the
## caller uses the real ground (a constant -0.32 there floated the grass out over falling hillsides).
const VERGE_NONE := -1.0e6
static func verge_y(world: WorldData, s: float, side: float, e: float) -> float:
	if e > 2.35 and not _banked(world, s, side):
		return VERGE_NONE
	var flat := -0.32
	if e < 0.22:
		flat = -0.015 * e / 0.22
	elif e < 1.5:
		flat = lerpf(-0.015, -0.04, (e - 0.22) / 1.28)
	elif e < 2.3:
		flat = lerpf(-0.04, -0.32, (e - 1.5) / 0.8)
	var i := clampi(int(round(s / world.spacing)), 0, world.route_n - 1)
	var bi := i * 2 + (1 if side > 0.0 else 0)
	if world.has_meta("verge_fall") and e >= 0.22:
		var vf: PackedFloat32Array = world.get_meta("verge_fall")
		if not is_nan(vf[bi * 3]):
			var fx := [0.22, 0.86, 1.5, 2.3]
			var fy := [-0.015, vf[bi * 3], vf[bi * 3 + 1], vf[bi * 3 + 2]]
			for j in 3:
				if e <= float(fx[j + 1]):
					return lerpf(float(fy[j]), float(fy[j + 1]), (e - float(fx[j])) / (float(fx[j + 1]) - float(fx[j])))
			return VERGE_NONE
	if not world.has_meta("verge_bank"):
		return flat
	var bank: Dictionary = world.get_meta("verge_bank")
	var bk: PackedFloat32Array = bank["k"]
	var k: float = bk[bi]
	if k <= 0.0 or e < 0.22:
		return flat
	# the bank's five columns lerped from the flat ones, then the height at e along that polyline
	var d: float = bank["dm"][bi]
	var xs := [0.22, lerpf(0.86, 0.5, k), lerpf(1.5, d, k), lerpf(2.3, d + 0.7, k)]
	var ys := [-0.015, lerpf(-0.0275, -0.02, k), lerpf(-0.04, float(bank["top"][bi]), k), lerpf(-0.32, float(bank["tuck"][bi]), k)]
	for j in 3:
		if e <= float(xs[j + 1]):
			return lerpf(float(ys[j]), float(ys[j + 1]), (e - float(xs[j])) / maxf(float(xs[j + 1]) - float(xs[j]), 0.01))
	return VERGE_NONE

static func _banked(world: WorldData, s: float, side: float) -> bool:
	if not world.has_meta("verge_bank"):
		return false
	var bk: PackedFloat32Array = world.get_meta("verge_bank")["k"]
	var i := clampi(int(round(s / world.spacing)), 0, world.route_n - 1)
	return bk[i * 2 + (1 if side > 0.0 else 0)] > 0.0

func _chunk(world: WorldData, a: int, b: int) -> ArrayMesh:
	# Cross-section: offsets relative to half-width and heights relative to the centreline.
	# [side, extra beyond half width (m), height offset (m)]
	# The verge is level with the tarmac (the builder keeps the ground only 0.1 m under the road, see
	# ceiling.py CLEAR): a flat grass strip out to 1.5 m, then a short tuck under the terrain.
	# (HD-2D: one more column a side, at 0.86 m on the straight line from 0.22 to 1.5 m, so the flat verge is
	# the same surface; on a steep country hillside, _banks, the outer columns become a grass bank instead.)
	const PROFILE := [[-1.0, 2.3, -0.32], [-1.0, 1.5, -0.04], [-1.0, 0.86, -0.0275], [-1.0, 0.22, -0.015], [-1.0, 0.0, 0.0],
		[0.0, 0.0, 0.05], [1.0, 0.0, 0.0], [1.0, 0.22, -0.015], [1.0, 0.86, -0.0275], [1.0, 1.5, -0.04], [1.0, 2.3, -0.32]]
	var cols := PROFILE.size()
	var bank: Dictionary = world.get_meta("verge_bank") if world.has_meta("verge_bank") else {}
	var bk: PackedFloat32Array = bank.get("k", PackedFloat32Array())
	var vfall: PackedFloat32Array = world.get_meta("verge_fall") if world.has_meta("verge_fall") else PackedFloat32Array()
	var row_x := PackedFloat32Array()
	var row_y := PackedFloat32Array()
	row_x.resize(cols)
	row_y.resize(cols)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var idx := PackedInt32Array()
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var rows := 0
	for i in range(a, b + 1):
		# Direction over +-2 samples, wrapping round a loop so the ribbon meets itself at the lap line.
		var ip := world._ridx(i - 2)
		var inx := world._ridx(i + 2)
		var fwd := Vector2(R[inx * S] - R[ip * S], R[inx * S + 2] - R[ip * S + 2]).normalized()
		var right := Vector3(-fwd.y, 0, fwd.x)
		var centre := Vector3(R[i * S], R[i * S + 1], R[i * S + 2])
		var hw: float = R[i * S + 4]
		var surf: float = R[i * S + 5]
		var s: float = R[i * S + 7]
		# On a bridge the grass verge stops at the parapet instead of sloping away into the air.
		var fb := world.bridge_weight(s) if not world.bridges.is_empty() else 0.0
		# Through a roundabout the lanes lie beside and across one another: no verge strip there (where
		# two lanes were not quite level, one's grass verge lay on the other's tarmac); the edge folds
		# straight down into the ground instead.
		var rbz := not world.roundabouts.is_empty() and world.in_roundabout_stretch(s)
		for c in cols:
			var pr: Array = PROFILE[c]
			var extra: float = pr[1]
			var drop: float = pr[2]
			if fb > 0.0 and extra > 0.3:
				var outer := c == 0 or c == cols - 1
				extra = lerpf(extra, 0.6 if outer else 0.45, fb)
				drop = lerpf(drop, -0.07 if outer else -0.03, fb)
			if rbz and extra > 0.0:
				drop = -0.16 if extra < 0.3 else -0.7
			var k := 0.0
			if not bk.is_empty() and extra > 0.3:
				k = bk[i * 2 + (1 if pr[0] > 0.0 else 0)]
			if k > 0.0:
				var bi := i * 2 + (1 if pr[0] > 0.0 else 0)
				var oc: int = mini(c, cols - 1 - c)          # 0 outer, 1 next, 2 the 0.86 m column
				var be := 0.5
				var bd := -0.02
				if oc == 1:
					be = bank["dm"][bi]
					bd = bank["top"][bi]
				elif oc == 0:
					be = float(bank["dm"][bi]) + 0.7
					bd = bank["tuck"][bi]
				extra = lerpf(extra, be, k)
				drop = lerpf(drop, bd, k)
			elif not vfall.is_empty() and extra > 0.3 and fb <= 0.0 and not rbz:
				# a country verge that falls away (_falls_all): its outer columns on the ground
				var fv: float = vfall[(i * 2 + (1 if pr[0] > 0.0 else 0)) * 3 + (2 - mini(c, cols - 1 - c))]
				if not is_nan(fv):
					drop = fv
			var off: float = pr[0] * (hw + extra)
			row_x[c] = off
			row_y[c] = drop
			var p := centre + right * off + Vector3(0, drop, 0)
			verts.append(p)
			var tilt := 0.0
			if c == 0: tilt = -0.4
			elif c == cols - 1: tilt = 0.4
			normals.append((Vector3.UP + right * tilt).normalized())
			uvs.append(Vector2(off, s))
			uv2s.append(Vector2(hw, surf))
		# A grass bank: its inner verge columns get the bank's slope in their normals (outer ones keep the tuck's tilt).
		if not bk.is_empty() and (bk[i * 2] > 0.0 or bk[i * 2 + 1] > 0.0):
			var base := verts.size() - cols
			for c in [1, 2, 3, cols - 4, cols - 3, cols - 2]:
				var cc: int = c
				var sl := (row_y[cc + 1] - row_y[cc - 1]) / maxf(absf(row_x[cc + 1] - row_x[cc - 1]), 0.05)
				# slope measured along +off (= +right): the normal leans against it
				if row_x[cc + 1] < row_x[cc - 1]:
					sl = -sl
				normals[base + cc] = (Vector3.UP - right * sl).normalized()
		rows += 1
	for r in rows - 1:
		var i := a + r
		# Skip stretches that duplicate an earlier pass along the same road.
		if R[i * S + 6] > 0.5 and R[(i + 1) * S + 6] > 0.5:
			continue
		for c in cols - 1:
			var p0 := r * cols + c
			var p1 := p0 + 1
			var p2 := p0 + cols
			var p3 := p2 + 1
			idx.append_array([p0, p2, p1, p1, p2, p3])
	if idx.is_empty():
		return null
	# Fix winding: Godot wants clockwise front faces seen from above.
	var t0 := verts[idx[0]]
	var t1 := verts[idx[1]]
	var t2 := verts[idx[2]]
	if (t1 - t0).cross(t2 - t0).y > 0.0:
		for k in range(0, idx.size(), 3):
			var tmp := idx[k + 1]
			idx[k + 1] = idx[k + 2]
			idx[k + 2] = tmp
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
