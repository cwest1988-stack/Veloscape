extends Node3D
## Warning-triangle signs counting down to each segment start, like roadworks signs:
## "SEGMENT / 500 m", 300 m, 200 m, 100 m, then "SEGMENT START" with the segment's name at the line.
## Rebuilt at every ride start from the route's segments (segments.gd), on the near-side verge.
## Each segment also gets a gate over the road at its start (red banner, "START") and at its
## finish (dark banner, "FINISH"): riding under the start gate is what sets the race off.
## Use via preload("res://scripts/segment_signs.gd").

const COUNTDOWN := [500.0, 300.0, 200.0, 100.0, 0.0]
const RED := Color(0.78, 0.08, 0.07)
const WHITE := Color(0.95, 0.95, 0.93)
const GREY := Color(0.55, 0.56, 0.57)
const DARK := Color(0.07, 0.08, 0.10)
const GREEN := Color(0.20, 0.36, 0.13)
const BLUE := Color(0.02, 0.27, 0.60)      # the blue of British "must do" signs
# Roundabout islands (owner, 19 Nov 2026, two reference pictures: a kerbed island with a ring of red
# block paving round a planted middle and blue arrow signs; yellow keep-left bollards on the islands
# that part the lanes; give-way triangles and double dashed lines at every way in).
const KERB := Color(0.64, 0.64, 0.61)      # pale concrete / granite kerb stones
const BRICK_A := Color(0.47, 0.17, 0.12)   # red block paving, two tones
const BRICK_B := Color(0.56, 0.24, 0.16)
const JOINT := Color(0.15, 0.11, 0.09)     # the sand joints between the blocks
const YELLOW := Color(0.96, 0.76, 0.04)    # keep-left bollards
const SOIL_GREEN := Color(0.17, 0.30, 0.11)
const FENCE_WOOD := Color(0.42, 0.34, 0.25) # weathered timber post-and-rail fence
const GATE_H := 5.2          # top of a gate's banner above the road (m); the chase camera passes under it
const GATE_BANNER := 1.15    # banner height (m)

var _labels: Array = []   # [{s, nodes: [Label3D]}], for hiding text outside the holo reveal

func build(world: WorldData, segs: Array, lib: MeshLib, tex: SharedTextures, keep_left: bool) -> void:
	for c in get_children():
		c.queue_free()
	_labels.clear()
	if world == null:
		return
	world.islands = []
	var end_gate: bool = world.kind == "out_and_back" and world.turn_s > 0.0
	if segs.is_empty() and not end_gate and world.turnarounds.is_empty():
		return
	var st_red := _st()
	var st_white := _st()
	var st_grey := _st()
	var st_dark := _st()
	var st_green := _st()
	var side := -1.0 if keep_left else 1.0
	_frame_mat = lib._props(0, Color(0.74, 0.76, 0.78), tex)       # brushed aluminium truss
	_sign_mat = lib._props(9, Color(1, 1, 1), tex)
	if _font == null:
		if ResourceLoader.exists("res://fonts/Jersey15-Regular.ttf"):
			_font = load("res://fonts/Jersey15-Regular.ttf")
		elif FileAccess.file_exists("res://fonts/Jersey15-Regular.ttf"):
			var jf := FontFile.new()
			if jf.load_dynamic_font("res://fonts/Jersey15-Regular.ttf") == OK:
				_font = jf
		elif ResourceLoader.exists("res://fonts/BarlowCondensed-ExtraBold.ttf"):
			_font = load("res://fonts/BarlowCondensed-ExtraBold.ttf")
	# A single-line route (ridden out and back): a gate at its far end, just before the turning
	# loop, and an island in the middle of each turning loop so it reads as a mini roundabout.
	if end_gate:
		_gate(world, world.turn_s - 1.0, "END", world.name, st_dark, st_white, st_grey)
	var st_blue := _st()
	var rb_mats := _rb_materials()
	var rb := {
		"kerb": _st(), "brick_a": _st(), "brick_b": _st(), "joint": _st(), "yellow": _st(),
		"bed": _st(), "hedge": _st(), "fence": _st(), "signs": _st(),
		"grey": st_grey, "white": st_white, "dark": st_dark, "blue": st_blue, "red": st_red,
		"bushes": PackedFloat32Array(),
		"hd_hedge": PackedFloat32Array(), "hd_hedge_low": PackedFloat32Array(),
		"trees_0": PackedFloat32Array(), "trees_1": PackedFloat32Array(), "trees_2": PackedFloat32Array(),
		"has_art": rb_mats["signs"] != null,
	}
	# Each ring once (a mapped roundabout the route goes over twice is still one island); the signs,
	# give-way markings, lane islands and arrows once for every pass over it.
	# Owner's roundabout rules (docs/roundabout_rules.md): every size from RL, one design for all.
	for rg in world.rings():
		if not world.owns_s(float(((rg["passes"] as Array)[0] as Dictionary)["s0"])):
			continue        # (a journey section: the next / previous section's roundabout; cuts keep clear of rings)
		var arms: Array = RL.arms(world, rg)
		rg["arms"] = arms
		_island(world, rg, rb)
		_edge_line(rg, arms, rb)
		_perimeter_boundaries(world, rg, arms, rb)
		if bool(rg.get("mapped", false)) and world.kind == "out_and_back":
			_splitters(world, rg, rb)          # the ground between the lanes in and out (painted on a mini)
		_arm_splitters(world, rg, arms, rb)    # every other road: a splitter on its centre line
		for ps in rg["passes"]:
			_roundabout(world, rg, ps, side, rb)
		_side_give_ways(world, rg, arms, side, rb)
		var desc: Array = []
		for a in arms:
			var lg0: Dictionary = a["legs"][0]
			desc.append("%s%s hw %.1f len %d split %.1f" % [lg0["kind"], "x2" if bool(a["split_legs"]) else "",
				float(a["hw"]), (lg0["pts"] as PackedVector3Array).size(), float(a.get("split_w", 0.0))])
		print("Roundabout at (%.0f, %.0f) R %.1f %s island %.1f: %s" % [(rg["c"] as Vector3).x, (rg["c"] as Vector3).z,
			RL.r_out(rg), "mini" if _is_mini(rg) else "regular", RL.island_r(rg), ", ".join(desc)])
	_route_give_ways(world, side, rb)
	_commit(st_green, lib._props(0, GREEN, tex))
	_commit(st_blue, lib._props(0, BLUE, tex))
	_commit(rb["kerb"], lib._props(0, KERB, tex))
	_commit(rb["brick_a"], lib._props(0, BRICK_A, tex))
	_commit(rb["brick_b"], lib._props(0, BRICK_B, tex))
	_commit(rb["joint"], lib._props(0, JOINT, tex))
	_commit(rb["yellow"], lib._props(0, YELLOW, tex))
	_commit(rb["fence"], lib._props(0, FENCE_WOOD, tex))
	_commit(rb["bed"], rb_mats["grass"] if rb_mats["grass"] != null else lib._props(0, SOIL_GREEN, tex))
	if rb_mats["hedge"] != null:
		_commit(rb["hedge"], rb_mats["hedge"])
	else:
		_commit(rb["hedge"], lib._props(0, GREEN, tex))
	if rb_mats["signs"] != null:
		_commit(rb["signs"], rb_mats["signs"])
	# Normal HD-2D pixel hedges (same HedgeRows shader, leaf cards, foot plants, and seasonal palette)
	var HR := preload("res://scripts/hedge_rows.gd")
	for mi: MeshInstance3D in HR.build_world_hedges(world, "hedge", rb["hd_hedge"], 0.0):
		add_child(mi)
	for mi: MeshInstance3D in HR.build_world_hedges(world, "hedge_low", rb["hd_hedge_low"], 0.35):
		add_child(mi)
	var bb: PackedFloat32Array = rb["bushes"]
	if bb.size() >= 16 and lib.near.has("bush"):
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = lib.near["bush"]
		mm.instance_count = bb.size() / 16
		mm.buffer = bb
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		add_child(mmi)
	for ti in 3:
		var tb: PackedFloat32Array = rb["trees_%d" % ti]
		var tkey := "tree_broad_%d" % ti
		if not lib.near.has(tkey):
			tkey = "tree_broad_0"
		if tb.size() >= 16 and lib.near.has(tkey):
			var tmm := MultiMesh.new()
			tmm.transform_format = MultiMesh.TRANSFORM_3D
			tmm.use_colors = true
			tmm.mesh = lib.near[tkey]
			tmm.instance_count = tb.size() / 16
			tmm.buffer = tb
			var tmmi := MultiMeshInstance3D.new()
			tmmi.multimesh = tmm
			add_child(tmmi)
	for sg in segs:
		var start: float = float(sg["start"])
		for d: float in COUNTDOWN:
			var s := start - d
			if s < 0.0:
				if not world.closed:
					continue
				s += world.length
			s = _clear_spot(world, s, side)
			if world.owns_s(s):
				_sign(world, s, side, d, str(sg["name"]), st_red, st_white, st_grey)
		var is_climb := str(sg.get("id", "")).begins_with("climb_") and not world.climb_info.is_empty()
		if not world.owns_s(start):
			pass
		elif is_climb and lib.near.has("climb_arch") and lib.has_meta("climb_arch_card"):
			_climb_arch(world, start, world.climb_info, lib.near["climb_arch"], lib.get_meta("climb_arch_card"),
				st_dark, st_red, st_white)
		else:
			_gate(world, start, "START", str(sg["name"]), st_red, st_white, st_grey)
		if world.owns_s(float(sg["end"])):
			_gate(world, float(sg["end"]), "SUMMIT" if str(sg.get("id", "")).begins_with("climb_") else "FINISH",
				str(sg["name"]), st_dark, st_white, st_grey)
	_commit(st_red, lib._props(0, RED, tex))
	_commit(st_white, lib._props(0, WHITE, tex))
	_commit(st_grey, lib._props(0, GREY, tex))
	_commit(st_dark, lib._props(0, DARK, tex))

static var _rb_mats_cache: Dictionary = {}

static func _load_pixel_tex(rel_path: String) -> ImageTexture:
	var full := Settings.assets_dir().path_join(rel_path)
	if not FileAccess.file_exists(full):
		return null
	var im := Image.load_from_file(full)
	if im == null or im.is_empty():
		return null
	return ImageTexture.create_from_image(im)

static func _rb_materials() -> Dictionary:
	if not _rb_mats_cache.is_empty():
		return _rb_mats_cache
	var out := {"signs": null, "grass": null, "hedge": null}
	var stex := _load_pixel_tex("textures_hd2d/country/roundabout_signs.png")
	if stex != null:
		var sm := StandardMaterial3D.new()
		sm.albedo_texture = stex
		sm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		sm.alpha_scissor_threshold = 0.5
		sm.roughness = 0.62
		sm.cull_mode = BaseMaterial3D.CULL_BACK
		out["signs"] = sm
	var gtex := _load_pixel_tex("textures_hd2d/country/roundabout_grass.png")
	if gtex != null:
		var gm := StandardMaterial3D.new()
		gm.albedo_texture = gtex
		gm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		gm.roughness = 0.94
		out["grass"] = gm
	var htex := _load_pixel_tex("textures_hd2d/country/roundabout_hedge.png")
	if htex != null:
		var hm := StandardMaterial3D.new()
		hm.albedo_texture = htex
		hm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		hm.roughness = 0.96
		out["hedge"] = hm
	_rb_mats_cache = out
	return out

## UK DMRB CD 116: a mini-roundabout has an Inscribed Circle Diameter (ICD = 2 * r_out) <= 28 m
## (or a tight central island < 6.0 m). Mini-roundabouts have a flush/domed white painted circle +
## 3 clockwise arrows (Diagram 1003.4) and Diagram 611.1 blue signs — NO raised kerb, NO chevrons,
## NO keep-left bollards.
static func _is_mini(circ: Dictionary) -> bool:
	return RL.is_mini(circ)

const RL := preload("res://scripts/roundabout_layout.gd")

static func _uv_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, uv: Rect2) -> void:
	var u0 := uv.position
	var u1 := Vector2(uv.position.x + uv.size.x, uv.position.y)
	var u2 := uv.position + uv.size
	var u3 := Vector2(uv.position.x, uv.position.y + uv.size.y)
	MeshLib._tri(st, a, b, c, n, u0, u1, u2)
	MeshLib._tri(st, a, c, d, n, u0, u2, u3)

## The island in the middle of a roundabout or turning loop (WorldData.rings()):
## - Mini-roundabout (ICD <= 29 m): a flat white painted disc with a low dome, its radius from
##   RL.island_r; no arrows, no kerb, no bushes or trees.
## - Normal / large roundabout: granite kerb, red block-paving HGV overrun apron, inner kerb,
##   pixel-art mown turf mound (roundabout_grass.png), sculpted pixel-art trimmed hedge beds
##   (hedge_tile_low.png), HD-2D pixel bushes, and 1-4 HD-2D broadleaf trees on large islands.
##   Its radius comes from RL.island_r. Nothing is painted on the ring (owner's rule 1).
func _island(world: WorldData, circ: Dictionary, rb: Dictionary) -> void:
	var c: Vector3 = circ["c"]
	var r_circ: float = float(circ["r"])
	var hw_circ: float = float(circ["hw"])
	var r: float = RL.island_r(circ)       # rule 2: from the ring's size, never over the ridden road
	var st_paint: SurfaceTool = rb["white"]
	if _is_mini(circ):
		# Rule 1: a mini's island IS a flat white painted disc with a low dome - no arrows or other paint
		# round it (owner, 2 Dec 2026: "no inner road markings").
		var lift_y := maxf(c.y + 0.068, _ground(world, c.x, c.z) + 0.036)
		_disc(st_paint, Vector3(c.x, lift_y, c.z), Vector3.RIGHT, Vector3.BACK, Vector3.UP, r, 32)
		var dome_r := r * 0.8
		var segs := 24
		var top := Vector3(c.x, lift_y + 0.032, c.z)
		for i in segs:
			var a0 := TAU * i / segs
			var a1 := TAU * (i + 1) / segs
			var p0 := Vector3(c.x + cos(a0) * dome_r, lift_y + 0.004, c.z + sin(a0) * dome_r)
			var p1 := Vector3(c.x + cos(a1) * dome_r, lift_y + 0.004, c.z + sin(a1) * dome_r)
			MeshLib._tri(st_paint, p0, p1, top, Vector3.UP)
		return
	if r < 1.5:
		return
	var st_kerb: SurfaceTool = rb["kerb"]
	var n := clampi(int(TAU * r / 0.5), 32, 140)
	var kh := 0.14                                   # kerb height above the road
	var apron := clampf(r * 0.20, 0.95, 1.5) if r >= 3.2 else 0.0
	var r_in := r - 0.22                             # inside of the outer kerb
	var r_bed := r_in - apron - (0.14 if apron > 0.0 else 0.0)
	var mound_h := clampf(r_bed * 0.075, 0.22, 0.60)
	var uv_scale := 1.0 / 3.2                        # 128 px grass tile per 3.2 m (~40 px/m HD-2D)
	for i in n:
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var face := (d0 + d1).normalized()
		var up := Vector3(0, kh, 0)
		# outer kerb: face and top
		MeshLib._quad(st_kerb, c + d0 * r - Vector3(0, 0.3, 0), c + d1 * r - Vector3(0, 0.3, 0), c + d1 * r + up, c + d0 * r + up, face)
		MeshLib._quad(st_kerb, c + d0 * r + up, c + d1 * r + up, c + d1 * r_in + up, c + d0 * r_in + up, Vector3.UP)
		if apron > 0.0:
			# the sand bed under the blocks (shows in the joints), then the inner kerb
			var j0 := Vector3(0, kh - 0.004, 0)
			var j1 := Vector3(0, kh + 0.026, 0)
			MeshLib._quad(rb["joint"], c + d0 * r_in + j0, c + d1 * r_in + j0, c + d1 * (r_in - apron) + j1, c + d0 * (r_in - apron) + j1, Vector3.UP)
			var k1 := Vector3(0, kh + 0.11, 0)
			var ra := r_in - apron
			MeshLib._quad(st_kerb, c + d0 * ra + j1, c + d1 * ra + j1, c + d1 * ra + k1, c + d0 * ra + k1, face)
			MeshLib._quad(st_kerb, c + d0 * ra + k1, c + d1 * ra + k1, c + d1 * r_bed + k1, c + d0 * r_bed + k1, Vector3.UP)
		# the grass bed: gently domed mound with world-space UVs for seamless pixel-art turf
		var e := Vector3(0, kh + (0.11 if apron > 0.0 else 0.0), 0)
		var top := c + Vector3(0, kh + (0.11 if apron > 0.0 else 0.0) + mound_h, 0)
		var p_e0 := c + d0 * r_bed + e
		var p_e1 := c + d1 * r_bed + e
		var mid0 := c + d0 * (r_bed * 0.5) + e + Vector3(0, mound_h * 0.72, 0)
		var mid1 := c + d1 * (r_bed * 0.5) + e + Vector3(0, mound_h * 0.72, 0)
		var uv_e0 := Vector2(p_e0.x * uv_scale, p_e0.z * uv_scale)
		var uv_e1 := Vector2(p_e1.x * uv_scale, p_e1.z * uv_scale)
		var uv_m0 := Vector2(mid0.x * uv_scale, mid0.z * uv_scale)
		var uv_m1 := Vector2(mid1.x * uv_scale, mid1.z * uv_scale)
		var uv_top := Vector2(top.x * uv_scale, top.z * uv_scale)
		var n_out := (Vector3.UP + face * 0.25).normalized()
		var n_in := (Vector3.UP + face * 0.10).normalized()
		MeshLib._tri(rb["bed"], p_e0, p_e1, mid1, n_out, uv_e0, uv_e1, uv_m1)
		MeshLib._tri(rb["bed"], p_e0, mid1, mid0, n_out, uv_e0, uv_m1, uv_m0)
		MeshLib._tri(rb["bed"], mid0, mid1, top, n_in, uv_m0, uv_m1, uv_top)
	# No road markings on the circulatory carriageway itself (plain clean tarmac from central kerb
	# to the junction mouths, matching UK standard normal roundabouts).
	# Also place a Diagram 515 chevron board + Diagram 606 Turn-Left sign facing any intersecting
	# side-road junction_arm that enters this roundabout (equal treatment for every road arm).
	if r >= 3.0 and not world.junction_arms.is_empty():
		var inset_a := apron + 0.85
		var bw_a := clampf(r * 0.28, 1.8, 2.5)
		var c2 := Vector2(c.x, c.z)
		for arm in world.junction_arms:
			var o_arm := int(arm["offset"]) * world.junction_stride + (world.junction_cols / 2) * world.junction_stride
			var jp := Vector2(world.junction_verts[o_arm], world.junction_verts[o_arm + 2])
			if jp.distance_to(c2) <= r_circ + hw_circ + 10.0:
				var rad_out := (jp - c2).normalized()
				var f_arm := Vector3(-rad_out.x, 0.0, -rad_out.y)   # arriving into the ring
				var r_arm := f_arm.cross(Vector3.UP).normalized()
				var bp_a: Vector3 = c - f_arm * maxf(r - inset_a, r * 0.45) + Vector3(0, 0.28, 0)
				_pixel_chevron_assembly(rb, bp_a, r_arm, -f_arm, bw_a)
	# The blocks: courses round the ring, each block its own quad, staggered, in two reds.
	if apron > 0.0:
		var courses := maxi(3, int(round(apron / 0.17)))
		var cw := apron / courses
		for q in courses:
			var ro := r_in - q * cw - 0.008
			var ri2 := r_in - (q + 1) * cw + 0.008
			var rm := (ro + ri2) * 0.5
			var nb := maxi(12, int(TAU * rm / 0.31))
			var y0 := kh + 0.002 + 0.03 * (float(q) / courses)
			var y1 := kh + 0.002 + 0.03 * (float(q + 1) / courses)
			for k in nb:
				var b0 := TAU * (k + 0.5 * (q % 2) + 0.03) / nb
				var b1 := TAU * (k + 0.5 * (q % 2) + 0.97) / nb
				var e0 := Vector3(cos(b0), 0, sin(b0))
				var e1 := Vector3(cos(b1), 0, sin(b1))
				var st_b: SurfaceTool = rb["brick_b"] if ((k * 7 + q * 13) % 5) < 2 else rb["brick_a"]
				MeshLib._quad(st_b, c + e0 * ro + Vector3(0, y0, 0), c + e1 * ro + Vector3(0, y0, 0),
					c + e1 * ri2 + Vector3(0, y1, 0), c + e0 * ri2 + Vector3(0, y1, 0), Vector3.UP)
	var bed_base_y := c.y + kh + (0.11 if apron > 0.0 else 0.0)
	var seed0 := c.x * 0.37 + c.z * 0.61
	# Normal HD-2D trimmed pixel-art hedge beds inside large roundabouts (r_bed >= 4.2 m),
	# built via HedgeRows ("hedge_low", evergreen privet) so they match every other pixel hedge.
	if r_bed >= 4.2:
		var n_arcs := 4 if r_bed >= 8.5 else 3
		var r_hedge := r_bed * 0.56
		var h_tall := clampf(1.0 + r_bed * 0.03, 1.0, 1.35)
		var h_depth := clampf(0.95 + r_bed * 0.04, 0.95, 1.45)
		var rot0 := fposmod(seed0, TAU)
		var hbuf: PackedFloat32Array = rb["hd_hedge_low"]
		for k in n_arcs:
			var a_start := rot0 + TAU * (float(k) + 0.14) / n_arcs
			var a_end := rot0 + TAU * (float(k) + 0.86) / n_arcs
			var arc_len := absf(a_end - a_start) * r_hedge
			var segs := clampi(int(arc_len / 2.2), 3, 14)
			for si in segs:
				var ang0 := lerpf(a_start, a_end, float(si) / segs)
				var ang1 := lerpf(a_start, a_end, float(si + 1) / segs)
				var x0 := c.x + cos(ang0) * r_hedge
				var z0 := c.z + sin(ang0) * r_hedge
				var x1 := c.x + cos(ang1) * r_hedge
				var z1 := c.z + sin(ang1) * r_hedge
				var dx := x1 - x0
				var dz := z1 - z0
				var ln := sqrt(dx * dx + dz * dz)
				if ln < 0.2:
					continue
				var tx := dx / ln
				var tz := dz / ln
				var mx := (x0 + x1) * 0.5
				var mz := (z0 + z1) * 0.5
				hbuf.append_array([tx * ln, 0.0, -tz * h_depth, mx, 0.0, h_tall, 0.0, c.y, tz * ln, 0.0, tx * h_depth, mz,
					1.0, 1.0, 1.0, 1.0])
		rb["hd_hedge_low"] = hbuf
	# Lush HD-2D pixel bushes arranged round the hedge beds & inner mound.
	var bushes: PackedFloat32Array = rb["bushes"]
	var count := clampi(int(r_bed * 1.5), 4, 22)
	for k in count:
		var fr := lerpf(0.32, 0.78, fposmod(sin(k * 19.31 + seed0) * 43758.5453, 1.0))
		var ang := k * 2.39996 + seed0
		var rad := fr * maxf(r_bed - 1.1, 0.4)
		var hgt := lerpf(1.35, 0.85, fr) * (0.85 + 0.35 * fposmod(sin(k * 12.9898 + seed0) * 43758.5453, 1.0))
		var wid := hgt * (1.15 + 0.25 * fposmod(sin(k * 78.233 + seed0) * 43758.5453, 1.0))
		var yaw := k * 1.7 + seed0
		var px := c.x + cos(ang) * rad
		var pz := c.z + sin(ang) * rad
		var py := bed_base_y + mound_h * (1.0 - fr * 0.7) - 0.12
		var shade := 0.86 + 0.18 * fposmod(sin(k * 31.7 + seed0) * 43758.5453, 1.0)
		bushes.append_array([cos(yaw) * wid, 0.0, sin(yaw) * wid, px, 0.0, hgt, 0.0, py, -sin(yaw) * wid, 0.0, cos(yaw) * wid, pz,
			shade * 0.92, shade * 1.02, shade * 0.84, 1.0])
	rb["bushes"] = bushes
	# HD-2D pixel-art broadleaf trees in the centre of large roundabouts (r_bed >= 5.5 m).
	if r_bed >= 5.5:
		var tree_spots: Array = []
		if r_bed >= 9.0:
			# Specimen central tree + 2-3 flanking trees in a natural copse
			tree_spots.append([0.0, 0.0, clampf(6.2 + r_bed * 0.14, 6.5, 8.6)])
			var n_flank := 3 if r_bed >= 12.0 else 2
			for k in n_flank:
				var ang := seed0 + 0.6 + TAU * float(k) / n_flank
				var rad := r_bed * (0.30 + 0.07 * fposmod(sin(k * 17.1 + seed0) * 43758.5453, 1.0))
				var th := clampf(4.8 + r_bed * 0.10, 4.8, 6.8) * (0.88 + 0.24 * fposmod(sin(k * 23.7 + seed0) * 43758.5453, 1.0))
				tree_spots.append([cos(ang) * rad, sin(ang) * rad, th])
		else:
			# Medium-large roundabout: 1 neat central specimen tree
			tree_spots.append([0.0, 0.0, clampf(5.0 + r_bed * 0.15, 5.2, 6.8)])
		for idx in tree_spots.size():
			var sp: Array = tree_spots[idx]
			var ox: float = sp[0]
			var oz: float = sp[1]
			var th: float = sp[2]
			var tw := th * 0.92
			var fr_t := clampf(Vector2(ox, oz).length() / maxf(r_bed, 1.0), 0.0, 1.0)
			var ty := bed_base_y + mound_h * (1.0 - fr_t * 0.65) - 0.15
			var yaw := seed0 + idx * 2.1
			var tkey := "trees_%d" % (int(abs(c.x + c.z) + idx) % 3)
			var tb: PackedFloat32Array = rb[tkey]
			tb.append_array([cos(yaw) * tw, 0.0, sin(yaw) * tw, c.x + ox, 0.0, th, 0.0, ty, -sin(yaw) * tw, 0.0, cos(yaw) * tw, c.z + oz,
				0.96, 1.0, 0.92, 1.0])
			rb[tkey] = tb

## Emit normal HD-2D pixel-art hedge pieces along an arbitrary 2D polyline `pts` (Vector2(x, z)),
## built by HedgeRows ("hedge") so roundabout perimeter hedges are 100% identical to roadside hedges.
func _perim_hedge_chain(world: WorldData, rb: Dictionary, pts: Array, height := 1.9, half_thick := 0.65) -> void:
	if pts.size() < 2:
		return
	var hbuf: PackedFloat32Array = rb["hd_hedge"]
	var depth := half_thick * 2.0
	for i in pts.size() - 1:
		var p0: Vector2 = pts[i]
		var p1: Vector2 = pts[i + 1]
		var d := p1 - p0
		var ln := d.length()
		if ln < 0.25:
			continue
		var tx := d.x / ln
		var tz := d.y / ln
		var mx := (p0.x + p1.x) * 0.5
		var mz := (p0.y + p1.y) * 0.5
		var gy := _ground(world, mx, mz)
		hbuf.append_array([tx * ln, 0.0, -tz * depth, mx, 0.0, height, 0.0, gy, tz * ln, 0.0, tx * depth, mz,
			1.0, 1.0, 1.0, 1.0])
	rb["hd_hedge"] = hbuf

## Build a terrain-hugging British 3-rail timber post-and-rail fence along a 2D polyline `pts`.
func _perim_fence_chain(world: WorldData, rb: Dictionary, pts: Array) -> void:
	if pts.size() < 2:
		return
	var st: SurfaceTool = rb["fence"]
	var post_h := 1.12
	var rail_ys := [0.34, 0.66, 0.96]
	for i in pts.size():
		var p2: Vector2 = pts[i]
		var gy := _ground(world, p2.x, p2.y)
		MeshLib._cylinder(st, Vector3(p2.x, gy - 0.18, p2.y), Vector3(p2.x, gy + post_h, p2.y), 0.065, 0.06, 6, true)
		if i > 0:
			var prev2: Vector2 = pts[i - 1]
			var py := _ground(world, prev2.x, prev2.y)
			var seg := p2 - prev2
			if seg.length_squared() < 0.04:
				continue
			var nrm2 := Vector2(-seg.y, seg.x).normalized()
			var nrm3 := Vector3(nrm2.x, 0.0, nrm2.y)
			for ry: float in rail_ys:
				var a0 := Vector3(prev2.x, py + ry - 0.045, prev2.y)
				var b0 := Vector3(p2.x, gy + ry - 0.045, p2.y)
				var b1 := Vector3(p2.x, gy + ry + 0.045, p2.y)
				var a1 := Vector3(prev2.x, py + ry + 0.045, prev2.y)
				MeshLib._quad(st, a0 + nrm3 * 0.03, b0 + nrm3 * 0.03, b1 + nrm3 * 0.03, a1 + nrm3 * 0.03, nrm3)
				MeshLib._quad(st, b0 - nrm3 * 0.03, a0 - nrm3 * 0.03, a1 - nrm3 * 0.03, b1 - nrm3 * 0.03, -nrm3)

## The route gives way where it is the minor road (owner, 2 Dec 2026: "following the real road priority
## and not just using the route made as the only road"; WorldData.arm_priority from the map's road
## classes): a double broken give-way line across the lane that arrives at the junction, at the edge of
## the major road's mouth, with whole dashes fitted to the lane, and the give-way triangle in that lane
## (_entry_triangle). Junction boxes (street_xings.gd), signals and roundabouts decide for themselves.
func _route_give_ways(world: WorldData, side: float, rb: Dictionary) -> void:
	var boxed := {}
	for b in world.junction_boxes:
		for r in b.get("roads", []):
			if int(r.get("arm", -1)) >= 0:
				boxed[int(r["arm"])] = true
	for ai in world.junction_arms.size():         # a side road just beyond a box is part of that junction
		for b in world.junction_boxes:
			if absf(float(world.junction_arms[ai]["s"]) - float(b["s"])) < float(b["r"]) + 20.0:
				boxed[ai] = true
	var signalled: Dictionary = preload("res://scripts/street_xings.gd").plan(world)["signal_arms"]
	var done: Array = []
	for ai in world.junction_arms.size():
		var arm: Dictionary = world.junction_arms[ai]
		if boxed.has(ai) or signalled.has(ai) or _arm_at_ring(world, arm):
			continue
		var pr: Dictionary = world.arm_priority(arm)
		var dir := float(pr["route_gives"])
		if dir == 0.0:
			continue
		var s_gw := float(arm["s"]) - dir * (float(arm["hw"]) + 2.5)    # the major road's edge, past its kerb
		if s_gw < 0.0 or s_gw > world.length or not world.owns_s(s_gw):
			continue
		var dup := false
		for d in done:
			if absf(float(d) - s_gw) < 6.0:
				dup = true
		if dup:
			continue
		done.append(s_gw)
		var lane_at := func(d: float, u: float) -> Vector3:
			var po := world.pose_at(clampf(s_gw - dir * d, 0.0, world.length))
			var rt: Vector3 = ((po["flat_forward"] as Vector3) * dir).cross(Vector3.UP) * side
			var hw := float(po["half_width"])
			return (po["pos"] as Vector3) + rt * u + Vector3(0, _paint_lift(u, hw) + 0.004, 0)
		var hw0 := float(world.pose_at(s_gw)["half_width"])
		var u0 := 0.2
		var u1 := hw0 - 0.15
		var n := maxi(1, int(round((u1 - u0) / 0.9)))
		var pitch := (u1 - u0) / n
		for row: float in [0.0, 0.45]:
			for k in n:
				var a := u0 + pitch * k + (pitch - 0.6) * 0.5
				var b := a + 0.6
				MeshLib._quad(rb["white"], lane_at.call(row, a), lane_at.call(row, b), lane_at.call(row + 0.2, b),
					lane_at.call(row + 0.2, a), Vector3.UP)
		_entry_triangle(rb, lane_at, {}, hw0)
		print("Route gives way at km %.2f (%s %s meets it)" % [s_gw / 1000.0, str(arm.get("osm", "")), "ahead" if dir > 0.0 else "behind"])

## A side road whose junction is at a roundabout (the ring's own give-way lines are drawn there).
static func _arm_at_ring(world: WorldData, arm: Dictionary) -> bool:
	var o := int(arm["offset"]) * world.junction_stride + (world.junction_cols / 2) * world.junction_stride
	var jp := Vector2(world.junction_verts[o], world.junction_verts[o + 2])
	for r in world.roundabouts:
		if jp.distance_to(Vector2(float(r["x"]), float(r["z"]))) <= float(r["r"]) + 12.0:
			return true
	return false

## Rule 3 (owner, 2 Dec 2026: "hedges/walls/fences will follow around and not stop"): from every road
## to the next one round the ring, ONE boundary: out along the first road's edge, round a curved
## bell-mouth, along the circle VERGE beyond the outer edge, round the next bell-mouth and out along
## that road to where the builder's own roadside starts again (RL.boundary_run). It only breaks where
## a road crosses it. Its kind is the first road's: a timber fence on open upland, a hedge elsewhere.
func _perimeter_boundaries(world: WorldData, circ: Dictionary, arms: Array, rb: Dictionary) -> void:
	var n := arms.size()
	if n == 0:
		return
	var side_arms: Array = world.arms_between(-1e9, 1e9) if not world.junction_arms.is_empty() else []
	for i in n:
		var a: Dictionary = arms[i]
		var b: Dictionary = arms[(i + 1) % n]
		var run := RL.boundary_run(circ, a, b, world)
		if run.size() < 2:
			continue
		var fence := _arm_side_zone(world, a, 1.0) == WorldData.ZONE_UPLAND
		var pts := _resample(run, 2.0 if fence else 1.6)
		# only where nothing else is: a road, a side road's tarmac, an island
		var cur: Array = []
		for p: Vector2 in pts:
			var clear := not world.on_road(p.x, p.y, 0.9) and not world.on_island(p.x, p.y) \
				and (side_arms.is_empty() or not world.on_arms(side_arms, p.x, p.y))
			if clear:
				cur.append(p)
			else:
				_boundary_piece(world, rb, cur, fence)
				cur = []
		_boundary_piece(world, rb, cur, fence)

func _boundary_piece(world: WorldData, rb: Dictionary, pts: Array, fence: bool) -> void:
	if pts.size() < 2:
		return
	if fence:
		_perim_fence_chain(world, rb, pts)
	else:
		_perim_hedge_chain(world, rb, pts, 1.45, 0.62)

## The roadside zone beside a road where its boundary comes from (the builder's roadside just past the
## roundabout), on the side towards increasing angle (sd +1). Side roads: the route's nearest zone.
static func _arm_side_zone(world: WorldData, arm: Dictionary, sd: float) -> int:
	for lg in arm["legs"]:
		if lg["kind"] == "side":
			continue
		# the way in points at the ring: its side towards increasing angle is the route's left
		var route_side := -sd if lg["kind"] == "in" else sd
		return world.zone_at(clampf(float(lg["s_far"]), 0.0, world.length), route_side)
	return WorldData.ZONE_NONE

## Points along a polyline every `step` m (ends kept).
static func _resample(line: PackedVector2Array, step: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if line.size() < 2:
		return line
	out.append(line[0])
	var carry := 0.0
	for k in line.size() - 1:
		var a := line[k]
		var b := line[k + 1]
		var seg := a.distance_to(b)
		var t := step - carry
		while t <= seg:
			out.append(a.lerp(b, t / seg))
			t += step
		carry = seg - (t - step)
	if out[out.size() - 1].distance_to(line[line.size() - 1]) > 0.3:
		out.append(line[line.size() - 1])
	return out

## Rule 1: the only line round the ring - solid white on its outer edge, broken at every road.
func _edge_line(circ: Dictionary, arms: Array, rb: Dictionary) -> void:
	var c: Vector3 = circ["c"]
	var R := RL.r_out(circ)
	var ri := R - RL.EDGE_IN - RL.EDGE_W * 0.5
	var ro := R - RL.EDGE_IN + RL.EDGE_W * 0.5
	var y := c.y + 0.068
	for arc: Vector2 in RL.edge_arcs(arms):
		var n := maxi(2, int(ceil((arc.y - arc.x) * R / 0.8)))
		for k in n:
			var a0 := lerpf(arc.x, arc.y, float(k) / n)
			var a1 := lerpf(arc.x, arc.y, float(k + 1) / n)
			var d0 := Vector3(cos(a0), 0, sin(a0))
			var d1 := Vector3(cos(a1), 0, sin(a1))
			MeshLib._quad(rb["white"], Vector3(c.x, y, c.z) + d0 * ri, Vector3(c.x, y, c.z) + d1 * ri,
				Vector3(c.x, y, c.z) + d1 * ro, Vector3(c.x, y, c.z) + d0 * ro, Vector3.UP)

## Rule 4 (owner, 2 Dec 2026: "split road for entry and exit with markings or street furniture"): a
## teardrop splitter on the centre line of every road that joins, wide end SPLIT_GAP outside the outer
## circle, tapering away from the ring. Raised and kerbed with a keep-left bollard on a regular
## roundabout; painted (white outline, hatched) on a mini. Roads whose lanes already part before the
## ring (out-and-back) get theirs from _splitters. Never in the rider's way: on the route it is kept
## 0.6 m clear of the riding line, and painted only if that leaves it too narrow to kerb.
func _arm_splitters(world: WorldData, circ: Dictionary, arms: Array, rb: Dictionary) -> void:
	var mini := _is_mini(circ)
	for arm in arms:
		if bool(arm["split_legs"]):
			continue
		var lg: Dictionary = arm["legs"][0]
		var pts: PackedVector3Array = lg["pts"]
		var sz := RL.splitter_size(circ, float(lg["hw"]))
		var L := minf(sz.x, float(pts.size() - 2) - RL.SPLIT_GAP)
		var W := sz.y
		if L < 2.0 or W < 0.3:
			continue
		var steps := 14
		# keep it clear of the riding line (route roads only)
		if lg["kind"] != "side":
			for k in steps + 1:
				var f := float(k) / steps
				var d := RL.SPLIT_GAP + f * L
				var s := float(lg["s_out"]) - float(lg["dir"]) * d
				var cp: Vector3 = world.pose_at(clampf(s, 0.0, world.length))["pos"]
				var rp: Vector3 = world.ride_pose(clampf(s, 0.0, world.length))["pos"]
				var room := Vector2(rp.x - cp.x, rp.z - cp.z).length() - 0.6
				var need := RL.splitter_half(W, f)
				if need > room:
					W *= maxf(room, 0.0) / need
		if W < 0.3:
			continue
		arm["split_w"] = W
		arm["split_l"] = L
		var left := []
		var right := []
		for k in steps + 1:
			var f := float(k) / steps
			var d := RL.SPLIT_GAP + f * L
			var fr: Dictionary = _along(pts, d)
			var hw_s := RL.splitter_half(W, f)
			var lift := 0.0 if (not mini and W >= RL.KERB_MIN) else (0.04 if lg["kind"] == "side" else _paint_lift(0.0, float(lg["hw"])))
			left.append((fr["p"] as Vector3) + (fr["n"] as Vector3) * hw_s + Vector3(0, lift, 0))
			right.append((fr["p"] as Vector3) - (fr["n"] as Vector3) * hw_s + Vector3(0, lift, 0))
		var outline: Array = left.duplicate()
		var rr := right.duplicate()
		rr.reverse()
		rr.remove_at(0)                       # the point is shared by both sides
		outline.append_array(rr)
		if mini or W < RL.KERB_MIN:
			_painted_island(rb, outline)
		else:
			_kerbed3(world, rb, outline)
			# the keep-left bollard near the point, where the island is still wide enough for it
			var fb := clampf(1.0 - pow(0.44 / W, 1.25), 0.2, 0.85)
			var frb: Dictionary = _along(pts, RL.SPLIT_GAP + fb * L)
			_bollard(rb, (frb["p"] as Vector3) + Vector3(0, 0.13, 0), -(frb["u"] as Vector3))

## Position (p), outward direction (u) and the left-hand normal towards increasing angle (n) at
## distance d along a centre line sampled every ~1 m.
static func _along(pts: PackedVector3Array, d: float) -> Dictionary:
	var acc := 0.0
	for k in pts.size() - 1:
		var seg := pts[k].distance_to(pts[k + 1])
		if acc + seg >= d or k == pts.size() - 2:
			var t := clampf((d - acc) / maxf(seg, 1e-4), 0.0, 1.0)
			var u := Vector3(pts[k + 1].x - pts[k].x, 0, pts[k + 1].z - pts[k].z).normalized()
			return {"p": pts[k].lerp(pts[k + 1], t), "u": u, "n": Vector3(-u.z, 0, u.x)}
		acc += seg
	return {"p": pts[0], "u": Vector3.FORWARD, "n": Vector3.RIGHT}

## A raised kerbed island from its outline (Vector3s at road level): kerb faces round it, a flat top
## 13 cm up, and the ground cover kept off it.
func _kerbed3(world: WorldData, rb: Dictionary, outline: Array) -> void:
	var kh := 0.13
	var flat := PackedVector2Array()
	for v: Vector3 in outline:
		flat.append(Vector2(v.x, v.z))
	if Geometry2D.is_polygon_clockwise(flat):
		flat.reverse()
		outline = outline.duplicate()
		outline.reverse()
	var cen := Vector2.ZERO
	for v in flat:
		cen += v
	cen /= float(flat.size())
	for k in outline.size():
		var p0: Vector3 = outline[k]
		var p1: Vector3 = outline[(k + 1) % outline.size()]
		var nrm2 := Vector2(p1.z - p0.z, p0.x - p1.x).normalized()
		if nrm2.dot(Vector2((p0.x + p1.x) * 0.5, (p0.z + p1.z) * 0.5) - cen) < 0.0:
			nrm2 = -nrm2
		MeshLib._quad(rb["kerb"], p0 - Vector3(0, 0.12, 0), p1 - Vector3(0, 0.12, 0), p1 + Vector3(0, kh, 0),
			p0 + Vector3(0, kh, 0), Vector3(nrm2.x, 0, nrm2.y))
	var tri := Geometry2D.triangulate_polygon(flat)
	for t in range(0, tri.size() - 2, 3):
		var a: Vector3 = outline[tri[t]]
		var b: Vector3 = outline[tri[t + 1]]
		var d: Vector3 = outline[tri[t + 2]]
		MeshLib._tri(rb["grey"], a + Vector3(0, kh, 0), b + Vector3(0, kh, 0), d + Vector3(0, kh, 0), Vector3.UP)
	for grown in Geometry2D.offset_polygon(flat, 0.4, Geometry2D.JOIN_ROUND):
		var gp: PackedVector2Array = grown
		if gp.size() >= 3 and not Geometry2D.is_polygon_clockwise(gp):
			var rect := Rect2(gp[0], Vector2.ZERO)
			for v in gp:
				rect = rect.expand(v)
			world.islands.append({"rect": rect, "poly": gp})

## A painted splitter (Diagram 1040 ghost island): a white outline 10 cm wide just inside its edge and
## diagonal hatching across it, at 45 degrees to its length, every 0.9 m. `outline`: Vector3s at the
## height the paint goes (any simple shape).
func _painted_island(rb: Dictionary, outline: Array) -> void:
	var st: SurfaceTool = rb["white"]
	var bw := 0.10
	var lift := Vector3(0, 0.004, 0)
	var flat := PackedVector2Array()
	var cen := Vector2.ZERO
	for v: Vector3 in outline:
		flat.append(Vector2(v.x, v.z))
		cen += Vector2(v.x, v.z)
	if flat.size() < 3:
		return
	cen /= float(flat.size())
	for k in outline.size():
		var p0: Vector3 = outline[k]
		var p1: Vector3 = outline[(k + 1) % outline.size()]
		var e := Vector3(p1.x - p0.x, 0, p1.z - p0.z)
		if e.length() < 0.02:
			continue
		var inw := Vector3(-e.z, 0, e.x).normalized()
		if Vector2(inw.x, inw.z).dot(cen - Vector2(p0.x, p0.z)) < 0.0:
			inw = -inw
		MeshLib._quad(st, p0 + lift, p1 + lift, p1 + inw * bw + lift, p0 + inw * bw + lift, Vector3.UP)
	var far := flat[0]
	for v in flat:
		if v.distance_to(cen) > far.distance_to(cen):
			far = v
	var ext := far.distance_to(cen) + 1.0
	var h := (far - cen).normalized().rotated(PI * 0.25)
	var across := Vector2(-h.y, h.x)
	var t := -ext
	while t <= ext:
		var o := cen + across * t
		for seg in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([o - h * ext, o + h * ext]), flat):
			var sg: PackedVector2Array = seg
			if sg.size() < 2 or sg[0].distance_to(sg[sg.size() - 1]) < 0.15:
				continue
			var a := sg[0]
			var b := sg[sg.size() - 1]
			var w := across * 0.12
			var ya := _nearest_y(outline, flat, a)
			var yb := _nearest_y(outline, flat, b)
			MeshLib._quad(st, Vector3(a.x, ya, a.y) + lift, Vector3(b.x, yb, b.y) + lift,
				Vector3(b.x + w.x, yb, b.y + w.y) + lift, Vector3(a.x + w.x, ya, a.y + w.y) + lift, Vector3.UP)
		t += 0.9

static func _nearest_y(outline: Array, flat: PackedVector2Array, p: Vector2) -> float:
	var best := 0
	for k in flat.size():
		if flat[k].distance_squared_to(p) < flat[best].distance_squared_to(p):
			best = k
	return (outline[best] as Vector3).y

## Give-way dashes (two rows, Diagram 1003) along the outer circle from angle a_in to a_out: whole
## dashes, evenly spaced, the gap stretched to fit (rule 2).
func _give_way_arc(rb: Dictionary, c: Vector3, r_arc: float, a_in: float, a_out: float, y: float) -> void:
	var da := wrapf(a_out - a_in, -PI, PI)
	var arc_len := absf(da) * r_arc
	if arc_len < 0.4:
		return
	var n_dashes := maxi(1, int(round(arc_len / 0.9)))
	var pitch := 1.0 / n_dashes
	var dash := minf(0.6 / maxf(arc_len, 0.01), pitch * 0.85)
	for k in n_dashes:
		var t0 := pitch * k + (pitch - dash) * 0.5
		var t1 := t0 + dash
		var d0 := Vector3(cos(a_in + da * t0), 0.0, sin(a_in + da * t0))
		var d1 := Vector3(cos(a_in + da * t1), 0.0, sin(a_in + da * t1))
		for r_off: float in [0.0, 0.45]:
			var ri := r_arc + r_off
			var ro := ri + 0.20
			MeshLib._quad(rb["white"], Vector3(c.x + d0.x * ri, y, c.z + d0.z * ri), Vector3(c.x + d1.x * ri, y, c.z + d1.z * ri),
				Vector3(c.x + d1.x * ro, y, c.z + d1.z * ro), Vector3(c.x + d0.x * ro, y, c.z + d0.z * ro), Vector3.UP)

## The lane-in half of a road at the outer circle: lateral offsets [from, to] on the side traffic
## arrives on (the left when keeping left), beside its splitter.
static func _entry_half(circ: Dictionary, arm: Dictionary, hw: float) -> Vector2:
	var w := float(arm.get("split_w", 0.0))
	return Vector2(maxf(0.25, w * 0.5 + 0.12), hw - 0.12)

## How far the lane in reaches from the centre line, d m back from the outer circle: past the
## splitter's edge there (its half width + 0.15 m).
static func _lane_from(arm: Dictionary, d: float) -> float:
	var w := float(arm.get("split_w", 0.0))
	var l := float(arm.get("split_l", 0.0))
	if w <= 0.0 or l <= 0.0:
		return 0.25
	var f := clampf((d - RL.SPLIT_GAP) / l, 0.0, 1.0) if d >= RL.SPLIT_GAP else 0.0
	return RL.splitter_half(w, f) + 0.15

## Give-way triangle (Diagram 1023) scaled to the lane it is in (owner, 2 Dec 2026: "scale road
## markings to fit, especially the entry to junction markings"): 3.75 x 1.25 m in a lane 2.6 m or wider,
## else 2.8 x 0.9 m, narrower still if the lane is; centred across the lane between the splitter and
## the kerb, its base 2 m back from the give-way line, its point towards the arriving traffic.
## `at(d, u)` gives the road surface point d m back from the circle, u m across towards the lane's side.
func _entry_triangle(rb: Dictionary, at: Callable, arm: Dictionary, hw: float) -> void:
	var big := true
	var L := 3.75
	var W := 1.25
	var u0 := 0.0
	var u1 := 0.0
	for _pass in 2:
		u0 = maxf(_lane_from(arm, 2.0), _lane_from(arm, 2.0 + L))
		u1 = hw - 0.2
		big = (u1 - u0) >= 2.6
		L = 3.75 if big else 2.8
		W = minf(1.25 if big else 0.9, (u1 - u0) - 0.3)
	if W < 0.45:
		return
	var uc := (u0 + u1) * 0.5
	var bl: Vector3 = at.call(2.0, uc - W * 0.5)
	var br: Vector3 = at.call(2.0, uc + W * 0.5)
	var apex: Vector3 = at.call(2.0 + L, uc)
	var cen := (bl + br + apex) / 3.0
	for seg in [[apex, bl], [bl, br], [br, apex]]:
		var q0: Vector3 = seg[0]
		var q1: Vector3 = seg[1]
		var e := Vector3(q1.x - q0.x, 0, q1.z - q0.z)
		var inw := Vector3(-e.z, 0, e.x).normalized()
		if inw.dot(cen - q0) < 0.0:
			inw = -inw
		MeshLib._quad(rb["white"], q0, q1, q1 + inw * 0.15, q0 + inw * 0.15, Vector3.UP)

## Side roads joining the ring get the same give-way line (on the outer circle, across their lane in)
## and give-way triangle as the route's roads. road.gd leaves their straight give-way paint off.
func _side_give_ways(world: WorldData, circ: Dictionary, arms: Array, side: float, rb: Dictionary) -> void:
	var c: Vector3 = circ["c"]
	var R := RL.r_out(circ)
	var sd := -side                     # keeping left (side -1), traffic arrives on the increasing-angle side
	for arm in arms:
		var lg: Dictionary = arm["legs"][0]
		if arm["legs"].size() != 1 or lg["kind"] != "side":
			continue
		var pts: PackedVector3Array = lg["pts"]
		var hw := float(lg["hw"])
		var fr := _along(pts, 0.0)
		var p0: Vector3 = fr["p"]
		var nn: Vector3 = fr["n"]
		var eh := _entry_half(circ, arm, hw)
		if eh.y <= eh.x + 0.4:
			continue
		var q_in := p0 + nn * sd * eh.x
		var q_out := p0 + nn * sd * eh.y
		_give_way_arc(rb, c, R - 0.05, atan2(q_in.z - c.z, q_in.x - c.x), atan2(q_out.z - c.z, q_out.x - c.x),
			maxf(c.y + 0.068, p0.y + 0.04))
		var side_at := func(d: float, u: float) -> Vector3:
			var fq: Dictionary = _along(pts, d)
			return (fq["p"] as Vector3) + (fq["n"] as Vector3) * sd * u + Vector3(0, 0.04, 0)
		_entry_triangle(rb, side_at, arm, hw)

## The splitter islands of a roundabout on an out-and-back route: wherever the lane into the ring and
## the lane out of it (the other leg) have ground between them, that ground - up to the ring's edge -
## is a kerbed island, with a keep-left bollard at its point if it is long enough to hold one. Without
## it the gap showed as a wedge of road-edge gravel and grass in the middle of the tarmac.
## Worked out as shapes: a sector outside the ring round each way in, less every pass's road and the
## ring; the pieces left that touch neither side of the sector are between two lanes.
func _splitters(world: WorldData, circ: Dictionary, rb: Dictionary) -> void:
	var c: Vector3 = circ["c"]
	var C := Vector2(c.x, c.z)
	var r_out: float = float(circ["r"]) + float(circ["hw"])
	var roads: Array = []
	for ps in circ["passes"]:
		var left := PackedVector2Array()
		var right := PackedVector2Array()
		var q := float(ps["a"]) - 6.0
		while q <= float(ps["b"]) + 6.0:
			var po := world.pose_at(clampf(q, 0.0, world.length))
			var rt: Vector3 = (po["flat_forward"] as Vector3).cross(Vector3.UP)
			var pp: Vector3 = po["pos"]
			var h := float(po["half_width"]) + 0.03
			left.append(Vector2(pp.x - rt.x * h, pp.z - rt.z * h))
			right.append(Vector2(pp.x + rt.x * h, pp.z + rt.z * h))
			q += 1.0
		right.reverse()
		left.append_array(right)
		roads.append(left)
	var disc := PackedVector2Array()
	for k in 90:
		disc.append(C + Vector2.from_angle(TAU * k / 90) * (r_out + 0.03))
	var done: Array = []
	var span := deg_to_rad(58.0)
	var reach := 34.0
	for ps in circ["passes"]:
		var ent: Vector3 = world.pose_at(maxf(float(ps["s0"]) - 7.0, 0.0))["pos"]
		var ang := (Vector2(ent.x, ent.z) - C).angle()
		var sector := PackedVector2Array()
		for k in 25:
			sector.append(C + Vector2.from_angle(ang - span + 2.0 * span * k / 24.0) * (r_out - 1.0))
		for k in 25:
			sector.append(C + Vector2.from_angle(ang + span - 2.0 * span * k / 24.0) * (r_out + reach))
		var pieces: Array = [sector]
		for cut in roads + [disc]:
			var nxt: Array = []
			for pc in pieces:
				for res in Geometry2D.clip_polygons(pc, cut):
					if not Geometry2D.is_polygon_clockwise(res):
						nxt.append(res)
			pieces = nxt
		for pc0 in pieces:
			var pc: PackedVector2Array = pc0
			var between := true
			var far := 0.0
			var near := 1e9
			var mid := Vector2.ZERO
			for v in pc:
				var da := absf(wrapf((v - C).angle() - ang, -PI, PI))
				var dv := v.distance_to(C)
				if da > span - deg_to_rad(1.5) or dv > r_out + reach - 0.5:
					between = false
					break
				far = maxf(far, dv)
				near = minf(near, dv)
				mid += v
			if not between or pc.size() < 3:
				continue
			mid /= float(pc.size())
			var dup := false
			for dn in done:
				if (dn as Vector2).distance_to(mid) < 2.5:
					dup = true
			if dup:
				continue
			for shr in Geometry2D.offset_polygon(pc, -0.07, Geometry2D.JOIN_ROUND):
				var isl: PackedVector2Array = shr
				if isl.size() < 3 or Geometry2D.is_polygon_clockwise(isl):
					continue
				var area := 0.0
				for k in isl.size():
					var w := isl[(k + 1) % isl.size()]
					area += isl[k].x * w.y - w.x * isl[k].y
				if absf(area) * 0.5 < 0.8:
					continue
				done.append(mid)
				var mini := _is_mini(circ)
				if mini:
					# rule 4, mini: flush with the road and painted (outline + hatching), no kerb or bollard
					_kerbed(rb, isl, c.y, 0.06)
					var paint: Array = []
					for v in isl:
						paint.append(Vector3(v.x, c.y + 0.064, v.y))
					_painted_island(rb, paint)
				else:
					_kerbed(rb, isl, c.y)
				for grown in Geometry2D.offset_polygon(isl, 0.4, Geometry2D.JOIN_ROUND):
					var gp: PackedVector2Array = grown
					if gp.size() >= 3 and not Geometry2D.is_polygon_clockwise(gp):
						var rect := Rect2(gp[0], Vector2.ZERO)
						for v in gp:
							rect = rect.expand(v)
						world.islands.append({"rect": rect, "poly": gp})
				if far - near > 2.8 and not mini:
					# the bollard near the point, where the island is wide enough to hold it
					var tip := isl[0]
					for v in isl:
						if v.distance_to(C) > tip.distance_to(C):
							tip = v
					var inw := (C - tip).normalized()
					var at := tip + inw * 1.1
					var wide := false
					for _k in 24:
						var sidev := Vector2(-inw.y, inw.x) * 0.32
						if Geometry2D.is_point_in_polygon(at + sidev, isl) and Geometry2D.is_point_in_polygon(at - sidev, isl):
							wide = true
							break
						at += inw * 0.3
					if wide:
						_bollard(rb, Vector3(at.x, c.y + 0.13, at.y), Vector3(inw.x, 0, inw.y))

## A kerbed island from its outline (x, z) at road level y: kerb faces round it and a flat top.
func _kerbed(rb: Dictionary, outline: PackedVector2Array, y: float, kh := 0.13) -> void:
	var st_kerb: SurfaceTool = rb["kerb"]
	var cen := Vector2.ZERO
	for v in outline:
		cen += v
	cen /= float(outline.size())
	for k in outline.size():
		var p0 := outline[k]
		var p1 := outline[(k + 1) % outline.size()]
		var nrm2 := Vector2(p1.y - p0.y, p0.x - p1.x).normalized()
		if nrm2.dot((p0 + p1) * 0.5 - cen) < 0.0:
			nrm2 = -nrm2
		MeshLib._quad(st_kerb, Vector3(p0.x, y - 0.12, p0.y), Vector3(p1.x, y - 0.12, p1.y), Vector3(p1.x, y + kh, p1.y),
			Vector3(p0.x, y + kh, p0.y), Vector3(nrm2.x, 0, nrm2.y))
	var tri := Geometry2D.triangulate_polygon(outline)
	for t in range(0, tri.size() - 2, 3):
		var a := outline[tri[t]]
		var b := outline[tri[t + 1]]
		var d := outline[tri[t + 2]]
		MeshLib._tri(rb["grey"], Vector3(a.x, y + kh, a.y), Vector3(b.x, y + kh, b.y), Vector3(d.x, y + kh, d.y), Vector3.UP)

## A UK keep-left bollard (Diagram 610) standing at `foot`, seen by traffic travelling along `fwd`.
## Uses the crisp pixel-art bollard face when available (with a solid 3D yellow/black body behind it).
func _bollard(rb: Dictionary, foot: Vector3, fwd: Vector3) -> void:
	var lat := fwd.cross(Vector3.UP).normalized()
	var back := -fwd
	if bool(rb.get("has_art", false)):
		# Solid 3D UK tapered bollard body (black plinth + yellow shell) + crisp pixel-art front face
		MeshLib._cylinder(rb["dark"], foot, foot + Vector3(0, 0.14, 0), 0.17, 0.16, 10, true)
		MeshLib._cylinder(rb["yellow"], foot + Vector3(0, 0.14, 0), foot + Vector3(0, 0.96, 0), 0.155, 0.135, 10, true)
		var fc := foot + back * 0.162 + Vector3(0, 0.50, 0)
		var hw := 0.24
		var hh := 0.48
		_uv_quad(rb["signs"],
			fc - lat * hw + Vector3(0, hh, 0), fc + lat * hw + Vector3(0, hh, 0),
			fc + lat * hw - Vector3(0, hh, 0), fc - lat * hw - Vector3(0, hh, 0),
			back, Rect2(0.75, 0.0, 0.25, 0.25))
		return
	MeshLib._cylinder(rb["yellow"], foot, foot + Vector3(0, 0.98, 0), 0.15, 0.14, 12, true)
	var fc2 := foot + back * 0.158 + Vector3(0, 0.66, 0)
	_disc(rb["white"], fc2, lat, Vector3.UP, back, 0.135, 18)
	_disc(rb["blue"], fc2 + back * 0.004, lat, Vector3.UP, back, 0.115, 18)
	_arrow(rb["white"], fc2 + back * 0.008, lat, Vector3.UP, back, Vector2(0.055, 0.055), Vector2(-0.06, -0.06), 0.035, 0.1, 0.075)

## Pixel-art UK circular or triangular sign face with galvanised metal back plate.
## `kind`: "mini" (Diagram 611.1), "left" (Diagram 606), "ahead" (Diagram 510 warning triangle).
func _pixel_sign(rb: Dictionary, centre: Vector3, lat: Vector3, face: Vector3, kind: String, radius := 0.42) -> void:
	if not bool(rb.get("has_art", false)):
		if kind == "ahead":
			_warn_triangle(rb, centre, lat, face, radius)
			return
		_blue_sign(rb["blue"], rb["white"], rb["grey"], centre, lat, face, "left" if kind == "left" else "mini")
		return
	var uv := Rect2(0.0, 0.0, 0.25, 0.25)
	if kind == "left":
		uv = Rect2(0.25, 0.0, 0.25, 0.25)
	elif kind == "ahead":
		uv = Rect2(0.50, 0.0, 0.25, 0.25)
	var tl := centre - lat * radius + Vector3(0, radius, 0)
	var tr := centre + lat * radius + Vector3(0, radius, 0)
	var br := centre + lat * radius - Vector3(0, radius, 0)
	var bl := centre - lat * radius - Vector3(0, radius, 0)
	_uv_quad(rb["signs"], tl, tr, br, bl, face, uv)
	# Galvanised grey backing plate (disc for circular signs, triangle for Diagram 510)
	if kind == "ahead":
		var bc := centre - face * 0.014
		var t0 := bc + Vector3(0, radius * 0.82, 0)
		var t1 := bc - Vector3(0, radius * 0.68, 0) - lat * (radius * 0.84)
		var t2 := bc - Vector3(0, radius * 0.68, 0) + lat * (radius * 0.84)
		MeshLib._tri(rb["grey"], t0, t1, t2, -face)
	else:
		_disc(rb["grey"], centre - face * 0.014, lat, Vector3.UP, -face, radius * 0.90, 20)

## Diagram 510 "roundabout ahead" drawn (no pixel art): a red-rimmed white triangle with the roundabout
## symbol - a dark ring - and a grey back.
func _warn_triangle(rb: Dictionary, centre: Vector3, lat: Vector3, face: Vector3, radius: float) -> void:
	var o := centre + face * 0.006
	var r := radius * 1.05
	_fan(rb["red"], o, lat, Vector3.UP, face, [Vector2(0, r), Vector2(-r * 0.87, -r * 0.5), Vector2(r * 0.87, -r * 0.5)])
	var w := r * 0.72
	_fan(rb["white"], o + face * 0.004, lat, Vector3.UP, face, [Vector2(0, w), Vector2(-w * 0.87, -w * 0.5), Vector2(w * 0.87, -w * 0.5)])
	_disc(rb["dark"], o + face * 0.008, lat, Vector3.UP, face, r * 0.22, 16)
	_disc(rb["white"], o + face * 0.012, lat, Vector3.UP, face, r * 0.13, 16)
	_fan(rb["grey"], centre - face * 0.01, lat, Vector3.UP, -face, [Vector2(0, r), Vector2(r * 0.87, -r * 0.5), Vector2(-r * 0.87, -r * 0.5)])

## Pixel-art UK Diagram 515 black-and-white chevron board (4 left-pointing chevrons) + Diagram 606
## blue Turn-Left circular sign mounted above it on twin galvanised posts.
func _pixel_chevron_assembly(rb: Dictionary, bp: Vector3, right: Vector3, face: Vector3, bw: float) -> void:
	var st_grey: SurfaceTool = rb["grey"]
	var bh := bw * (64.0 / 192.0)
	for sgn: float in [-1.0, 1.0]:
		var post: Vector3 = bp + right * sgn * (bw * 0.5 - 0.16) - face * 0.05
		MeshLib._cylinder(st_grey, post - Vector3(0, 0.35, 0), post + Vector3(0, 0.88 + bh, 0), 0.036, 0.036, 8, true)
	var bo: Vector3 = bp + Vector3(0, 0.88, 0)
	if bool(rb.get("has_art", false)):
		var tl := bo - right * (bw * 0.5) + Vector3(0, bh, 0)
		var tr := bo + right * (bw * 0.5) + Vector3(0, bh, 0)
		var br := bo + right * (bw * 0.5)
		var bl := bo - right * (bw * 0.5)
		_uv_quad(rb["signs"], tl, tr, br, bl, face, Rect2(0.0, 0.25, 0.75, 0.25))
		_fan(st_grey, bo - face * 0.016, right, Vector3.UP, -face,
			[Vector2(-bw * 0.5, 0.0), Vector2(bw * 0.5, 0.0), Vector2(bw * 0.5, bh), Vector2(-bw * 0.5, bh)])
	else:
		_fan(rb["dark"], bo, right, Vector3.UP, face, [Vector2(-bw * 0.5, 0), Vector2(bw * 0.5, 0), Vector2(bw * 0.5, bh), Vector2(-bw * 0.5, bh)])
		_fan(st_grey, bo - face * 0.016, right, Vector3.UP, -face, [Vector2(-bw * 0.5, 0), Vector2(bw * 0.5, 0), Vector2(bw * 0.5, bh), Vector2(-bw * 0.5, bh)])
	# Diagram 606 blue Turn-Left circular sign mounted on a short central stem above the chevron board
	var stem_bot := bp - face * 0.05 + Vector3(0, 0.88 + bh - 0.04, 0)
	var sign_c := bp + Vector3(0, 0.88 + bh + 0.44, 0)
	MeshLib._cylinder(st_grey, stem_bot, sign_c - face * 0.05, 0.034, 0.034, 8, true)
	_pixel_sign(rb, sign_c, right, face, "left", 0.40)

## Find the route distance `s` along an arm (marching outward from `s_mouth` along `-dir_sign`)
## where the arm crosses the roundabout's outer circumference (`r_out = r + hw`).
## All give-way lines, triangles, and splitter islands start at or outside this boundary so
## nothing ever encroaches onto the circulatory carriageway.
func _arm_outer_s(world: WorldData, circ: Dictionary, s_mouth: float, dir_sign: float, is_mini: bool) -> float:
	var c: Vector3 = circ["c"]
	var c2 := Vector2(c.x, c.z)
	var r_circ := float(circ["r"])
	var hw_circ := float(circ["hw"])
	var r_target := r_circ + hw_circ + 0.15      # rule 1: the outer circle, minis included
	var s := s_mouth
	for _step in 60:
		var po := world.pose_at(clampf(s, 0.0, world.length))
		var p: Vector3 = po["pos"]
		if Vector2(p.x, p.z).distance_to(c2) >= r_target:
			return s
		s -= dir_sign * 0.4
		if s <= 0.0 or s >= world.length:
			break
	return s

## The road (RL.arms, stored on the ring by build) that crosses the outer circle at `at`;
## {"split_legs": true} (no splitter) if none.
static func _arm_at(circ: Dictionary, at: Vector3) -> Dictionary:
	var c: Vector3 = circ["c"]
	var ang := atan2(at.z - c.z, at.x - c.x)
	var best: Dictionary = {"split_legs": true}
	var best_d := RL.ARM_MERGE
	for arm in circ.get("arms", []):
		var d := absf(wrapf(float(arm["ang"]) - ang, -PI, PI))
		if d < best_d:
			best_d = d
			best = arm
	return best

## Equal-priority UK roundabout approach & entry treatment for ONE arm (`s_mouth` where the arm
## meets the ring, `dir_sign = +1.0` for arriving along +route, `-1.0` for arriving along -route
## on the oncoming lane of a two-way exit arm). All markings and splitter islands are anchored to
## the roundabout's outer circumference (`s_outer`) so nothing encroaches onto the circulatory ring.
func _rb_arm_entry(world: WorldData, circ: Dictionary, s_mouth: float, dir_sign: float, side: float,
		one_way: bool, is_mini: bool, rb: Dictionary) -> void:
	var st_grey: SurfaceTool = rb["grey"]
	var st_white: SurfaceTool = rb["white"]
	var c: Vector3 = circ["c"]
	var r_island: float = RL.island_r(circ)
	var s_outer := _arm_outer_s(world, circ, s_mouth, dir_sign, is_mini)
	var entry := world.pose_at(clampf(s_outer, 0.0, world.length))
	var f: Vector3 = (entry["flat_forward"] as Vector3) * dir_sign   # direction of traffic arriving at the ring
	var right := f.cross(Vector3.UP)
	var face := -f                                                   # signs face arriving traffic
	# Approach sign on the nearside verge for traffic arriving along this arm:
	# - Mini-roundabout: Diagram 611.1 (blue circular mini-roundabout sign), ~14 m before outer edge.
	# - Normal roundabout: Diagram 510 (red warning triangle, roundabout ahead), ~28 m before outer edge.
	var sign_back := 14.0 if is_mini else 28.0
	var s_sign := clampf(s_outer - dir_sign * sign_back, 0.0, world.length)
	var ap := world.pose_at(s_sign)
	var af: Vector3 = (ap["flat_forward"] as Vector3) * dir_sign
	var ar := af.cross(Vector3.UP)
	var sp: Vector3 = (ap["pos"] as Vector3) + ar * side * (float(ap["half_width"]) + 1.35)
	sp.y = _ground(world, sp.x, sp.z)
	MeshLib._cylinder(st_grey, sp - Vector3(0, 0.3, 0), sp + Vector3(0, 2.15, 0), 0.04, 0.04, 8, true)
	if is_mini:
		_pixel_sign(rb, sp + Vector3(0, 2.15, 0) - af * 0.05, ar, -af, "mini", 0.42)
	else:
		_pixel_sign(rb, sp + Vector3(0, 2.22, 0) - af * 0.05, ar, -af, "ahead", 0.48)
	# Diagram 1003.3 Give-way line: broken dashes curving cleanly along the roundabout's outer
	# circumference (`r_out`) across the arriving lane(s) only — matching UK aerial roundabout geometry.
	var gw := world.pose_at(clampf(s_outer, 0.0, world.length))
	var gf: Vector3 = (gw["flat_forward"] as Vector3) * dir_sign
	var gr := gf.cross(Vector3.UP) * side
	var go: Vector3 = gw["pos"]
	var ghw: float = gw["half_width"]
	var r_arc := RL.r_out(circ) - 0.05
	var u_start := (-ghw + 0.2) if one_way else _entry_half(circ, _arm_at(circ, go), ghw).x
	var u_end := ghw - 0.12
	if u_end > u_start + 0.4:
		var p_in := go + gr * u_start
		var p_out := go + gr * u_end
		_give_way_arc(rb, c, r_arc, atan2(p_in.z - c.z, p_in.x - c.x), atan2(p_out.z - c.z, p_out.x - c.x),
			maxf(c.y + 0.068, go.y + 0.055))
	# Diagram 1023 give-way triangle in the lane in, scaled to it (_entry_triangle).
	var arm_here := _arm_at(circ, go)
	var lane_at := func(d: float, u: float) -> Vector3:
		var po := world.pose_at(clampf(s_outer - dir_sign * d, 0.0, world.length))
		var pf: Vector3 = (po["flat_forward"] as Vector3) * dir_sign
		var pr := pf.cross(Vector3.UP) * side
		var uu := (-float(po["half_width"]) + 0.2 + u) if one_way else u
		return (po["pos"] as Vector3) + pr * uu + Vector3(0, _paint_lift(uu, float(po["half_width"])) + 0.004, 0)
	if one_way:
		_entry_triangle(rb, lane_at, {}, ghw * 2.0 - 0.2)
	else:
		_entry_triangle(rb, lane_at, arm_here, ghw)
	if is_mini:
		return
	# (the splitter on this road is _arm_splitters' / _splitters')
	# Central island: Diagram 515 black-and-white chevron board + Diagram 606 blue Turn-Left sign
	# directly facing arriving traffic on this arm.
	if r_island >= 3.0:
		var apron := clampf(r_island * 0.20, 0.95, 1.5) if r_island >= 3.2 else 0.0
		var inset := apron + 0.85
		var bp: Vector3 = c - f * maxf(r_island - inset, r_island * 0.45) + Vector3(0, 0.28, 0)
		var bw := clampf(r_island * 0.28, 1.8, 2.5)
		_pixel_chevron_assembly(rb, bp, right, face, bw)

## Authentic UK roundabout markings and street furniture (clockwise flow, equal priority):
## Every arm entering the roundabout — both the rider's entry arm (s0) AND the oncoming entry
## lane on the rider's exit arm (s1, when two-way) — receives identical give-way lines, triangles,
## signs, splitter islands, and chevron boards so no single road appears to have priority.
func _roundabout(world: WorldData, circ: Dictionary, t: Dictionary, side: float, rb: Dictionary) -> void:
	var is_mini := _is_mini(circ)
	# On an out-and-back route the way into a mapped roundabout is a one-way lane of its own
	# (the way out is the other leg's): give-way lines span the full width of the entry leg.
	var one_way := bool(circ.get("mapped", false)) and world.kind == "out_and_back"
	var s0 := float(t["s0"])
	var s1 := float(t["s1"])
	# 1. Rider's entry arm into the roundabout (traffic arriving along +route at s0)
	_rb_arm_entry(world, circ, s0, 1.0, side, one_way, is_mini, rb)
	# 2. Oncoming entry lane on the rider's exit arm (traffic arriving along -route at s1):
	#    on a two-way road this is an equal-priority entrance into the roundabout!
	if not one_way:
		_rb_arm_entry(world, circ, s1, -1.0, side, false, is_mini, rb)

## A round blue sign, 76 cm across with a white rim: "left" = a white arrow pointing to the viewer's
## left (turn left), "mini" = three white arrows chasing clockwise (mini-roundabout).
## `lat` is the viewer's right, `face` points at the viewer.
func _blue_sign(st_blue: SurfaceTool, st_white: SurfaceTool, st_grey: SurfaceTool, centre: Vector3,
		lat: Vector3, face: Vector3, what: String) -> void:
	_disc(st_white, centre, lat, Vector3.UP, face, 0.38)
	_disc(st_grey, centre - face * 0.01, lat, Vector3.UP, -face, 0.38)
	_disc(st_blue, centre + face * 0.004, lat, Vector3.UP, face, 0.35)
	var o := centre + face * 0.008
	if what == "left":
		_arrow(st_white, o, lat, Vector3.UP, face, Vector2(0.21, 0.0), Vector2(-0.25, 0.0), 0.09, 0.27, 0.2)
	else:
		for k in 3:
			var a0 := PI * 0.5 + 0.55 - k * TAU / 3.0
			_arc_arrow(st_white, o, lat, Vector3.UP, face, Vector2.ZERO, 0.2, a0, a0 - 1.45, 0.07, 0.17, 0.13)

## How far above the route's height paint must sit to lie on the road: the ribbon is crowned
## (road.gd PROFILE: 5 cm higher in the middle than at the edges), plus a hair so it doesn't flicker.
static func _paint_lift(u: float, hw: float) -> float:
	return 0.05 * (1.0 - clampf(absf(u) / maxf(hw, 0.5), 0.0, 1.0)) + 0.014

static func _p(o: Vector3, ax: Vector3, ay: Vector3, v: Vector2) -> Vector3:
	return o + ax * v.x + ay * v.y

## A flat convex shape in the plane through o with axes ax / ay, facing n.
static func _fan(st: SurfaceTool, o: Vector3, ax: Vector3, ay: Vector3, n: Vector3, pts: Array) -> void:
	for i in range(1, pts.size() - 1):
		MeshLib._tri(st, _p(o, ax, ay, pts[0]), _p(o, ax, ay, pts[i]), _p(o, ax, ay, pts[i + 1]), n)

static func _disc(st: SurfaceTool, o: Vector3, ax: Vector3, ay: Vector3, n: Vector3, r: float, segs := 28) -> void:
	var pts: Array = []
	for i in segs:
		pts.append(Vector2(cos(TAU * i / segs), sin(TAU * i / segs)) * r)
	_fan(st, o, ax, ay, n, pts)

## A straight arrow from a to b in the plane.
static func _arrow(st: SurfaceTool, o: Vector3, ax: Vector3, ay: Vector3, n: Vector3, a: Vector2, b: Vector2,
		shaft: float, head_w: float, head_l: float) -> void:
	var d := (b - a).normalized()
	var s := Vector2(-d.y, d.x)
	var neck := b - d * head_l
	_fan(st, o, ax, ay, n, [a + s * shaft * 0.5, a - s * shaft * 0.5, neck - s * shaft * 0.5, neck + s * shaft * 0.5])
	_fan(st, o, ax, ay, n, [neck + s * head_w * 0.5, neck - s * head_w * 0.5, b])

## An arrow bent round part of a circle: from angle a0 to a1 (radians) at radius r about c.
static func _arc_arrow(st: SurfaceTool, o: Vector3, ax: Vector3, ay: Vector3, n: Vector3, c: Vector2, r: float,
		a0: float, a1: float, shaft: float, head_w: float, head_l: float) -> void:
	var a_neck := a1 - signf(a1 - a0) * head_l / r
	var steps := 10
	for i in steps:
		var e0 := Vector2.from_angle(lerpf(a0, a_neck, float(i) / steps))
		var e1 := Vector2.from_angle(lerpf(a0, a_neck, float(i + 1) / steps))
		_fan(st, o, ax, ay, n, [c + e0 * (r - shaft * 0.5), c + e0 * (r + shaft * 0.5), c + e1 * (r + shaft * 0.5), c + e1 * (r - shaft * 0.5)])
	var en := Vector2.from_angle(a_neck)
	_fan(st, o, ax, ay, n, [c + en * (r - head_w * 0.5), c + en * (r + head_w * 0.5), c + Vector2.from_angle(a1) * r])

## A race gantry over the road at a segment's start or finish (owner, 15 Nov 2026: "create a nicer
## looking banner for segment start and end"): square aluminium truss legs on weighted feet, a truss
## beam across, and a printed banner hung under it - a red gradient with light swooshes for START,
## black with chequered-flag bands and accent stripes for FINISH (and END) - with the word in the
## HUD's Barlow Condensed and the segment's name under it; a start line or a chequered finish band
## painted across the road.
const BANNER_H := 1.45           # m of printed banner
const TRUSS_W := 0.42            # m across a truss section
static var _banner_tex := {}     # "start" / "finish" -> ImageTexture (generated once)
static var _font: FontFile = null

func _gate(world: WorldData, s: float, word: String, seg_name: String,
		st_face: SurfaceTool, st_white: SurfaceTool, st_grey: SurfaceTool) -> void:
	var finish := word != "START"
	var pose := world.pose_at(clampf(s, 0.0, world.length))
	var flat: Vector3 = pose["flat_forward"]
	var right := flat.cross(Vector3.UP).normalized()
	var hw: float = pose["half_width"]
	var c: Vector3 = pose["pos"]
	var reach := hw + 1.15
	var top := c.y + GATE_H
	var face := -flat                      # towards the rider coming up to the gate
	var st_frame := _st()
	for sgn: float in [-1.0, 1.0]:
		var p: Vector3 = c + right * reach * sgn
		p.y = minf(_ground(world, p.x, p.z), c.y)
		_truss(st_frame, p - Vector3(0, 0.2, 0), Vector3(p.x, top + TRUSS_W * 0.5, p.z), right, flat)
		_box(st_face, p + Vector3(0, 0.07, 0), right * 0.5, Vector3(0, 0.09, 0), flat * 0.5)   # weighted foot
	var beam_y := top
	_truss(st_frame, c - right * (reach + TRUSS_W * 0.5) + Vector3(0, beam_y - c.y, 0),
		c + right * (reach + TRUSS_W * 0.5) + Vector3(0, beam_y - c.y, 0), flat, Vector3.UP)
	_commit(st_frame, _frame_mat)
	# The printed banner, both faces, hung just under the beam.
	var half := right * (reach - 0.25)
	var hi := Vector3(c.x, beam_y - TRUSS_W * 0.5 - 0.05, c.z)
	var lo := hi - Vector3(0, BANNER_H, 0)
	var stb := _st()
	for side_f: float in [1.0, -1.0]:
		var off := face * 0.03 * side_f
		var n := face * side_f
		var l := -half if side_f > 0.0 else half       # image left = the reader's left on both faces
		var r := half if side_f > 0.0 else -half
		MeshLib._quad(stb, hi + l + off, hi + r + off, lo + r + off, lo + l + off, n)
	var tex := _banner_texture("finish" if finish else "start")
	var bm: ShaderMaterial = _sign_mat.duplicate()
	bm.set_shader_parameter("detail_tex", tex)
	_commit(stb, bm)
	# Lettering on the front (labels in front of the print).
	var basis := Basis(right, Vector3.UP, face)
	var mid := (lo + hi) * 0.5 + face * 0.05
	var nm := seg_name if seg_name.length() <= 30 else seg_name.substr(0, 29) + "."
	var big := _label(word, mid + Vector3(0, 0.2, 0), basis, 190)
	var small := _label(nm.to_upper(), mid - Vector3(0, 0.46, 0), basis, 62)
	for lb in [big, small]:
		lb.modulate = WHITE
		lb.outline_size = 14
		lb.outline_modulate = Color(0.05, 0.05, 0.07, 0.85)
		if _font != null:
			lb.font = _font
	_labels.append({"s": s, "nodes": [big, small]})
	# Paint across the road: a start line, or a chequered finish band.
	if finish:
		var cells := maxi(4, int(round(2.0 * hw / 0.6)))
		var cw := 2.0 * hw / float(cells)
		for row in 2:
			for k in cells:
				var dark := (k + row) % 2 == 0
				var u0 := -hw + cw * k
				var a := s - 0.6 + 0.6 * row
				_road_quad(world, dark, st_face, st_white, a, a + 0.6, u0, u0 + cw)
	else:
		_road_quad(world, false, st_face, st_white, s - 0.15, s + 0.15, -hw + 0.1, hw - 0.1)

## The start of a climb from the Climbs page (owner, 21 Nov 2026: "new climb start arch, add details to
## arch"): the inflatable arch (assets/models/climb_arch, tools/make_climb_arch.py) over the road, its
## decorated side towards the rider, sized to the road, with the climb's own details: the name and its
## number in the top 100 on the banner, and two boards on the legs - distance and climbing on the left,
## average and steepest gradient on the right. A white start line is painted under it.
## card: arch.json, in the unit fit (longest horizontal side 1, base on y 0).
const ARCH_MARGIN := 0.8          # m from the road edge to the inside of a leg
const ARCH_K := Vector2(8.5, 11.0)  # metres per unit up / along: never squatter or taller than this

func _climb_arch(world: WorldData, s: float, info: Dictionary, mesh: Mesh, card: Dictionary,
		st_dark: SurfaceTool, st_red: SurfaceTool, st_white: SurfaceTool) -> void:
	var pose := world.pose_at(clampf(s, 0.0, world.length))
	var flat: Vector3 = pose["flat_forward"]
	var right := flat.cross(Vector3.UP).normalized()
	var face := -flat                      # the decorated side looks back down the road at the rider
	var hw: float = pose["half_width"]
	var c: Vector3 = pose["pos"]
	var kx := (hw + ARCH_MARGIN) / maxf(float(card.get("opening_half", 0.25)), 0.05)
	var ky := clampf(kx, ARCH_K.x, ARCH_K.y)
	# stood on the lower of the road and the ground under its legs
	var base_y := c.y
	for sgn: float in [-1.0, 1.0]:
		var foot := c + right * sgn * (hw + ARCH_MARGIN + 0.08 * kx)
		base_y = minf(base_y, _ground(world, foot.x, foot.z))
	var origin := Vector3(c.x, base_y - 0.05, c.z)
	var xf := Transform3D(Basis(right * kx, Vector3.UP * ky, face * ky), origin)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = xf
	add_child(mi)
	var at := func(u: float, v: float, w: float) -> Vector3: return xf * Vector3(u, v, w)
	var basis := Basis(right, Vector3.UP, face)
	var nodes: Array = []
	# Banner: the climb's name, and under it its place in the list.
	var bn: Dictionary = card["banner"]
	var bw := (float(bn["x1"]) - float(bn["x0"])) * kx
	var bh := (float(bn["y1"]) - float(bn["y0"])) * ky
	var bc: Vector3 = at.call((float(bn["x0"]) + float(bn["x1"])) * 0.5, (float(bn["y0"]) + float(bn["y1"])) * 0.5, float(bn["z"])) + face * 0.06
	var title := str(info.get("name", "Climb")).to_upper()
	var sub := "CLIMB START"
	if int(info.get("n", 0)) > 0:
		sub += "   ·   No. %d OF THE UK TOP 100" % int(info["n"])
	nodes.append(_fit_label(title, bc + Vector3(0, bh * 0.12, 0), basis, bw * 0.88, bh * 0.5, DARK))
	nodes.append(_fit_label(sub, bc - Vector3(0, bh * 0.3, 0), basis, bw * 0.8, bh * 0.16, DARK))
	# Boards on the legs: drawn flat in front of the cloth (dark, a red band across the top).
	var imperial := str(Settings.units) == "imperial"
	var km := float(info.get("length_m", 0.0)) / 1000.0
	var dist := ("%.2f mi" % (km * 0.621371)) if imperial else ("%.2f km" % km if km < 10.0 else "%.1f km" % km)
	var gain := float(info.get("gain_m", 0.0))
	var up := ("%d ft" % int(round(gain * 3.28084))) if imperial else ("%d m" % int(round(gain)))
	var texts := [["DISTANCE", dist, "CLIMBING", up],
		["AVERAGE", "%.1f%%" % float(info.get("avg_pct", 0.0)), "STEEPEST", "%d%%" % int(round(float(info.get("max_pct", 0.0))))]]
	var boards: Array = card.get("boards", [])
	for k in mini(boards.size(), 2):
		var bd: Dictionary = boards[k]
		var x0 := float(bd["x0"])
		var x1 := float(bd["x1"])
		var y0 := float(bd["y0"])
		var y1 := float(bd["y1"])
		var z := float(bd["z"])
		var band := y1 - (y1 - y0) * 0.16
		for side_f: float in [1.0, -1.0]:      # both faces (the back one is only seen from behind)
			var zz := z if side_f > 0.0 else z - 0.004
			var nrm := face * side_f
			var a: Vector3 = at.call(x0, y1, zz)
			var b: Vector3 = at.call(x1, y1, zz)
			var cc: Vector3 = at.call(x1, y0, zz)
			var d: Vector3 = at.call(x0, y0, zz)
			var bm: Vector3 = at.call(x1, band, zz)
			var am: Vector3 = at.call(x0, band, zz)
			if side_f > 0.0:
				MeshLib._quad(st_red, a, b, bm, am, nrm)
				MeshLib._quad(st_dark, am, bm, cc, d, nrm)
			else:
				MeshLib._quad(st_dark, b, a, d, cc, nrm)
		var w := (x1 - x0) * kx
		var hh := (band - y0) * ky
		var t: Array = texts[k]
		var cx := (x0 + x1) * 0.5
		var front := face * 0.03
		nodes.append(_fit_label("THE CLIMB" if k == 0 else "GRADIENT",
			at.call(cx, (band + y1) * 0.5, z) + front, basis, w * 0.86, (y1 - band) * ky * 0.6, WHITE))
		for row in 2:
			var top := band - (band - y0) * (0.08 + 0.46 * row)
			nodes.append(_fit_label(str(t[row * 2]), at.call(cx, top - (band - y0) * 0.07, z) + front, basis, w * 0.8, hh * 0.09, Color(0.96, 0.8, 0.1)))
			nodes.append(_fit_label(str(t[row * 2 + 1]), at.call(cx, top - (band - y0) * 0.26, z) + front, basis, w * 0.86, hh * 0.24, WHITE))
	_labels.append({"s": s, "nodes": nodes})
	# The start line across the road.
	_road_quad(world, false, st_dark, st_white, s - 0.15, s + 0.15, -hw + 0.1, hw - 0.1)

## A label whose text fits in width x height metres (as large as both allow), in the HUD's Barlow.
func _fit_label(text: String, pos: Vector3, basis: Basis, width: float, height: float, colour: Color) -> Label3D:
	const PX := 128
	var l := _label(text, pos, basis, PX)
	if _font != null:
		l.font = _font
	var cap := 0.72                        # cap height / font size (Barlow Condensed)
	var ps := height / (PX * cap)
	var tw := 0.0
	if l.font != null:
		tw = l.font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, PX).x
	if tw > 0.0:
		ps = minf(ps, width / tw)
	l.pixel_size = maxf(ps, 0.0005)
	l.modulate = colour
	l.outline_size = 0
	return l

var _frame_mat: Material = null    # set in build (the props material: aluminium grey, honours the reveal)
var _sign_mat: ShaderMaterial = null

## A square truss from a to b: four chords and zig-zag bracing on each face. u, v: the two directions
## across it.
func _truss(st: SurfaceTool, a: Vector3, b: Vector3, u: Vector3, v: Vector3) -> void:
	var h := TRUSS_W * 0.5
	var corners := [u * h + v * h, u * h - v * h, -u * h - v * h, -u * h + v * h]
	for cn in corners:
		MeshLib._cylinder(st, a + cn, b + cn, 0.028, 0.028, 6, false)
	var L := a.distance_to(b)
	var n := maxi(1, int(L / 0.5))
	for f in 4:
		var c0: Vector3 = corners[f]
		var c1: Vector3 = corners[(f + 1) % 4]
		for i in n:
			var t0 := float(i) / float(n)
			var t1 := float(i + 1) / float(n)
			var p0 := a.lerp(b, t0) + (c0 if i % 2 == 0 else c1)
			var p1 := a.lerp(b, t1) + (c1 if i % 2 == 0 else c0)
			MeshLib._cylinder(st, p0, p1, 0.014, 0.014, 4, false)

## Box from its centre and half-extent vectors.
static func _box(st: SurfaceTool, c: Vector3, ax: Vector3, ay: Vector3, az: Vector3) -> void:
	for f in [[ax, 1], [ax, -1], [ay, 1], [ay, -1], [az, 1], [az, -1]]:
		var axis: Vector3 = f[0]
		var sg: int = f[1]
		var n := axis.normalized() * sg
		var u := ay if axis != ay else az
		var w := az if axis != az else ax
		var q := c + axis * sg
		MeshLib._quad(st, q - u - w, q + u - w, q + u + w, q - u + w, n)

## A painted patch on the (crowned) road from s0 to s1 and u0 to u1 across it.
func _road_quad(world: WorldData, dark: bool, st_dark: SurfaceTool, st_white: SurfaceTool,
		s0: float, s1: float, u0: float, u1: float) -> void:
	var P := func(s: float, u: float) -> Vector3:
		var po := world.pose_at(clampf(s, 0.0, world.length))
		var f: Vector3 = po["flat_forward"]
		var hw: float = po["half_width"]
		var lift := 0.05 * (1.0 - clampf(absf(u) / maxf(hw, 0.5), 0.0, 1.0)) + 0.016
		return (po["pos"] as Vector3) + f.cross(Vector3.UP).normalized() * u + Vector3(0, lift, 0)
	MeshLib._quad(st_dark if dark else st_white, P.call(s0, u0), P.call(s1, u0), P.call(s1, u1), P.call(s0, u1), Vector3.UP)

## The banner print, generated once per kind: 1024 x 160 px, the word and name go on top as labels.
static func _banner_texture(kind: String) -> ImageTexture:
	if _banner_tex.has(kind):
		return _banner_tex[kind]
	var W := 1024
	var H := 160
	var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
	var accent := Color(1.0, 0.54, 0.12)
	for y in H:
		var fy := float(y) / float(H - 1)
		for x in W:
			var fx := float(x) / float(W - 1)
			var col: Color
			if kind == "start":
				col = Color(0.80, 0.06, 0.12).lerp(Color(0.45, 0.02, 0.07), clampf(fy * 0.7 + absf(fx - 0.5) * 0.6, 0.0, 1.0))
				# light swooshes towards both ends
				var d := absf(fx - 0.5) * 2.0
				var sw := fmod((d * 9.0 - fy * 1.6) + 10.0, 1.0)
				if d > 0.62 and sw < 0.18:
					col = col.lerp(Color(1.0, 0.35, 0.3), 0.35 * smoothstep(0.62, 0.9, d))
				if y < 7 or y >= H - 7:
					col = Color(0.97, 0.97, 0.95)
			else:
				col = Color(0.10, 0.11, 0.13).lerp(Color(0.02, 0.02, 0.03), clampf(fy * 0.8 + absf(fx - 0.5) * 0.4, 0.0, 1.0))
				var band := y < 26 or y >= H - 26
				if band:
					var cy := (y if y < 26 else y - (H - 26)) / 13
					var cx := x / 26
					col = Color(0.95, 0.95, 0.93) if (cx + cy) % 2 == 0 else Color(0.03, 0.03, 0.04)
				elif y < 31 or y >= H - 31:
					col = accent
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	_banner_tex[kind] = t
	return t

## In the holo style only what's inside the reveal corridor shows; the sign meshes do that in their
## shader, the text labels are switched here.
func update(rider_s: float, length: float, closed: bool, holo: bool, ahead: float, behind: float) -> void:
	for g in _labels:
		var rel: float = float(g["s"]) - rider_s
		if closed:
			rel = wrapf(rel, -length * 0.5, length * 0.5)
		var vis := not holo or (rel < ahead + 6.0 and rel > -behind)
		for l in g["nodes"]:
			(l as Label3D).visible = vis

## Step back from bridges and side-road mouths (up to ~18 m) so the sign stands on open verge.
func _clear_spot(world: WorldData, s: float, side: float) -> float:
	for _k in 4:
		var pose := world.pose_at(s)
		var flat: Vector3 = pose["flat_forward"]
		var hw: float = pose["half_width"]
		var p: Vector3 = pose["pos"] + flat.cross(Vector3.UP) * side * (hw + 1.4)
		if not world.on_bridge(s) and not world.on_arms(world.arms_between(s - 5.0, s + 5.0), p.x, p.z):
			return s
		s = maxf(s - 6.0, 0.0)
	return s

func _sign(world: WorldData, s: float, side: float, d: float, seg_name: String,
		st_red: SurfaceTool, st_white: SurfaceTool, st_grey: SurfaceTool) -> void:
	var pose := world.pose_at(s)
	var flat: Vector3 = pose["flat_forward"]
	var right := flat.cross(Vector3.UP)
	var hw: float = pose["half_width"]
	var p: Vector3 = pose["pos"] + right * side * (hw + 1.4)
	p.y = _ground(world, p.x, p.z)
	# Face the oncoming rider, turned a little towards the road.
	var face := (-flat - right * side * 0.14).normalized()
	var lat := Vector3.UP.cross(face).normalized()   # across the face, left to right as you read it
	MeshLib._cylinder(st_grey, p - Vector3(0, 0.3, 0), p + Vector3(0, 2.8, 0), 0.04, 0.04, 8, true)
	# Triangle: red border, white middle, grey back.
	var tc := p + Vector3(0, 2.32, 0) + face * 0.05
	var r := 0.52
	var t0 := tc + Vector3(0, r, 0)
	var t1 := tc - Vector3(0, r * 0.5, 0) - lat * (r * 0.866)
	var t2 := tc - Vector3(0, r * 0.5, 0) + lat * (r * 0.866)
	MeshLib._tri(st_red, t0, t1, t2, face)
	MeshLib._tri(st_grey, t0, t1, t2, -face)
	var ic := tc + face * 0.006
	MeshLib._tri(st_white, ic + (t0 - tc) * 0.66, ic + (t1 - tc) * 0.66, ic + (t2 - tc) * 0.66, face)
	# Plate underneath.
	var pc := p + Vector3(0, 1.58, 0) + face * 0.05
	var hx := lat * 0.5
	var hy := Vector3(0, 0.23, 0)
	MeshLib._quad(st_white, pc - hx - hy, pc + hx - hy, pc + hx + hy, pc - hx + hy, face)
	MeshLib._quad(st_grey, pc - hx - hy, pc + hx - hy, pc + hx + hy, pc - hx + hy, -face)
	var basis := Basis(lat, Vector3.UP, face)
	var nodes: Array = []
	nodes.append(_label("!", tc + face * 0.012 - Vector3(0, 0.06, 0), basis, 96))
	if d > 0.0:
		nodes.append(_label("SEGMENT\n%d m" % int(d), pc + face * 0.006, basis, 46))
	else:
		var nm := seg_name if seg_name.length() <= 18 else seg_name.substr(0, 17) + "."
		nodes.append(_label("SEGMENT START\n" + nm, pc + face * 0.006, basis, 36))
	_labels.append({"s": s, "nodes": nodes})

func _label(text: String, pos: Vector3, basis: Basis, size: int) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = 0.0035
	l.modulate = Color(0.05, 0.05, 0.05)
	l.outline_size = 0
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	l.double_sided = false
	l.transform = Transform3D(basis, pos)
	add_child(l)
	return l

func _ground(world: WorldData, x: float, z: float) -> float:
	var ij := Vector2i(int(floor(x / world.tile_size)), int(floor(z / world.tile_size)))
	if world.tile_exists(ij):
		world.load_tile_heights(ij)
	return world.height_at(x, z)

static func _st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

func _commit(st: SurfaceTool, mat: Material) -> void:
	var mesh := st.commit()
	if mesh == null or mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	add_child(mi)
