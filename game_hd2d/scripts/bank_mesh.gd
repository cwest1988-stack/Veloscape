extends RefCounted
## V-014: the lined banks as drawn (water.gd builds them after the ribbons), from the plan's runs (water_banks.gd).
## Per side of a run, for each wall piece the plan kept (breaks at roads, side roads and lakes): an upright wall face
## from below the bed to the coping's underside, the coping slab (front, underside, top, back lip), the flat strip behind
## it (a canal's gravel towpath on one side, grass on the other), a skirt down from the strip's outer edge and a grass
## apron on past it over the terrain's dip by the water (see APRON_TO). A cap
## closes the section at every break; a box end gets an end wall with coping and the strip wrapped round it.
## One node per terrain tile (a piece goes in the tile of its middle), no shadows, gone past the 4 m terrain LOD.
## Materials: bank_wall.gdshader (part in UV2.x: 0 brick, 1 coping, 2 mouth), bank_strip.gdshader (layer in COLOR.r).

const WaterBanks := preload("res://scripts/water_banks.gd")
const WALL_SHADER := preload("res://shaders/bank_wall.gdshader")
const STRIP_SHADER := preload("res://shaders/bank_strip.gdshader")
const VIS_END := 700.0                    # x the terrain LOD factor: where the terrain's 4 m grid ends
const GRAVEL := 6.0                       # terrain texture layers (strip COLOR.r * 10)
const GRASS := 0.0
const SKIRT := 0.10                       # the skirt reaches this below the water
# The apron past a strip's edge, over the dip the water's ceiling leaves in the terrain (water_banks.dry_heights): from
# the strip's edge to APRON_TO past the wall face, in APRON_CUTS across and <= APRON_STEP along, at the dry heights +
# APRON_LIFT (under the road where it reaches one), starting flush with the strip's edge and easing down to them (a
# strip above the ground ends in a grass slope, not a face); a quad only where it stands APRON_NEED above the drawn ground.
const APRON_TO := 5.8
const APRON_CUTS := 3
const APRON_STEP := 1.0
const APRON_LIFT := 0.02
const APRON_NEED := 0.03
const APRON_ROAD := 0.10                  # below the dry height where a vertex is on a road or side road

## A growing triangle list (front faces clockwise, as MeshLib._tri).
class Buf:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var col := PackedColorArray()

	func tri(a: Vector3, b: Vector3, c: Vector3, nrm: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, part: float, w: float, cl: Color) -> void:
		if (b - a).cross(c - a).dot(nrm) > 0.0:
			var t := b
			b = c
			c = t
			var tu := ub
			ub = uc
			uc = tu
		for p in [[a, ua], [b, ub], [c, uc]]:
			var q: Vector3 = p[0]
			v.append(q)
			n.append(nrm)
			uv.append(p[1])
			uv2.append(Vector2(part, q.y - w))
			col.append(cl)

	## a-b-c-d round the quad; UVs: (along, y) unless given
	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, nrm: Vector3, part: float, w: float, cl: Color,
			ua := Vector2.INF, ub := Vector2.INF, uc := Vector2.INF, ud := Vector2.INF) -> void:
		if ua == Vector2.INF:
			ua = Vector2(a.x + a.z, a.y)
			ub = Vector2(b.x + b.z, b.y)
			uc = Vector2(c.x + c.z, c.y)
			ud = Vector2(d.x + d.z, d.y)
		tri(a, b, c, nrm, ua, ub, uc, part, w, cl)
		tri(a, c, d, nrm, ua, uc, ud, part, w, cl)

static func build_into(parent: Node3D, world, tex) -> void:
	var banks = world.banks
	if banks == null or (banks.runs as Array).is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var mats := _materials(tex)
	var bufs := {}                        # [tile, "wall0" / "wall1" / "strip"] -> Buf
	var ctx := {"world": world, "bufs": bufs, "ts": float(world.tile_size), "hc": {}, "aprons": 0}
	for r: Dictionary in banks.runs:
		ctx["wall"] = "wall1" if bool(r["blue"]) else "wall0"
		ctx["tint"] = r["tint"]
		for side in 2:
			var pieces: Array = r["keep"][side]
			var total: float = r["cum"][-1]
			for pc in pieces:
				_piece(ctx, r, side, float(pc[0]), float(pc[1]))
				# a cap where the wall breaks (and at an open end: the water goes on)
				for e in 2:
					var s := float(pc[e])
					var at_end := s <= 0.001 or s >= total - 0.001
					var end_i := 0 if s <= 0.001 else 1
					if not at_end or int(r["ends"][end_i]) == WaterBanks.END_OPEN:
						_cap(ctx, r, side, s, -1.0 if e == 0 else 1.0)
		for e in 2:
			if int(r["ends"][e]) == WaterBanks.END_FREE:
				_box_end(ctx, r, e)
	var lod: float = Settings.lod_for("terrain", Settings.quality_preset())
	var root := Node3D.new()
	root.name = "Banks"
	parent.add_child(root)
	var tris := 0
	var nodes := {}
	for key in bufs:
		var b: Buf = bufs[key]
		if b.v.is_empty():
			continue
		var ij: Vector2i = key[0]
		if not nodes.has(ij):
			var mi := MeshInstance3D.new()
			mi.mesh = ArrayMesh.new()
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.visibility_range_end = VIS_END * lod
			mi.visibility_range_end_margin = 10.0
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			mi.name = "bank_%d_%d" % [ij.x, ij.y]
			root.add_child(mi)
			nodes[ij] = mi
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = b.v
		arr[Mesh.ARRAY_NORMAL] = b.n
		arr[Mesh.ARRAY_TEX_UV] = b.uv
		arr[Mesh.ARRAY_TEX_UV2] = b.uv2
		arr[Mesh.ARRAY_COLOR] = b.col
		var mesh: ArrayMesh = (nodes[ij] as MeshInstance3D).mesh
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(mesh.get_surface_count() - 1, mats[key[1]])
		tris += b.v.size() / 3
	print("BANKS: meshes %d tiles, %d triangles (apron quads %d), %.0f ms" % [nodes.size(), tris, int(ctx["aprons"]),
		(Time.get_ticks_usec() - t0) / 1000.0])

static func _buf(ctx: Dictionary, at: Vector2, kind: String) -> Buf:
	var ts: float = ctx["ts"]
	var key := [Vector2i(floori(at.x / ts), floori(at.y / ts)), kind]
	var bufs: Dictionary = ctx["bufs"]
	if not bufs.has(key):
		bufs[key] = Buf.new()
	return bufs[key]

## The walls, coping and strip of one side from s0 to s1 along the run.
static func _piece(ctx: Dictionary, r: Dictionary, side: int, s0: float, s1: float) -> void:
	var cum: PackedFloat32Array = r["cum"]
	var n := cum.size()
	var k := clampi(cum.bsearch(s0, true) - 1, 0, n - 2)
	while k < n - 1 and cum[k] < s1:
		var a := maxf(s0, cum[k])
		var b := minf(s1, cum[k + 1])
		if b - a > 0.01:
			_section(ctx, r, side, k, a, b)
		k += 1

## The values at distance s along segment k: [centre, mitre, W, C, S].
static func _at(r: Dictionary, side: int, k: int, s: float) -> Array:
	var cum: PackedFloat32Array = r["cum"]
	var t := clampf((s - cum[k]) / maxf(cum[k + 1] - cum[k], 1e-6), 0.0, 1.0)
	var P: PackedVector2Array = r["P"]
	var M: PackedVector2Array = r["M"]
	return [P[k].lerp(P[k + 1], t), M[k].lerp(M[k + 1], t), lerpf(r["W"][k], r["W"][k + 1], t),
		lerpf(r["C"][side][k], r["C"][side][k + 1], t), lerpf(r["S"][side][k], r["S"][side][k + 1], t)]

static func _section(ctx: Dictionary, r: Dictionary, side: int, k: int, sa: float, sb: float) -> void:
	var world = ctx["world"]
	var sg := 1.0 if side == 0 else -1.0
	var A := _at(r, side, k, sa)
	var B := _at(r, side, k, sb)
	var d: Vector2 = r["D"][k]
	var out := Vector3(-d.y * sg, 0.0, d.x * sg)        # away from the water
	var rw: float = r["rw"]
	var cope: float = r["cope"]
	var bed: float = r["bed"]
	var mid: Vector2 = ((A[0] as Vector2) + (B[0] as Vector2)) * 0.5
	var wall := _buf(ctx, mid, ctx["wall"])
	var strip := _buf(ctx, mid, "strip")
	var tint: Color = ctx["tint"]
	var wa: float = A[2]
	var wb: float = B[2]
	var ca: float = A[3]
	var cb: float = B[3]
	var p := func(F: Array, e: float, y: float) -> Vector3:
		var c: Vector2 = F[0]
		var m: Vector2 = F[1]
		return Vector3(c.x + m.x * e * sg, y, c.y + m.y * e * sg)
	var ua := Vector2(sa, 0.0)
	var ub := Vector2(sb, 0.0)
	# wall face (brick: UV = metres along, height)
	wall.quad(p.call(A, rw, wa - bed - 0.3), p.call(B, rw, wb - bed - 0.3), p.call(B, rw, cb - WaterBanks.COPE_T),
		p.call(A, rw, ca - WaterBanks.COPE_T), -out, 0.0, wa, Color.WHITE,
		Vector2(sa, wa - bed - 0.3), Vector2(sb, wb - bed - 0.3), Vector2(sb, cb - WaterBanks.COPE_T), Vector2(sa, ca - WaterBanks.COPE_T))
	# coping: front, underside, top, back lip (UV.x = metres along: the slab joints)
	var e0 := rw - WaterBanks.COPE_OVER
	var e1 := rw + cope
	wall.quad(p.call(A, e0, ca - WaterBanks.COPE_T), p.call(B, e0, cb - WaterBanks.COPE_T), p.call(B, e0, cb), p.call(A, e0, ca),
		-out, 1.0, wa, tint, ua, ub, ub, ua)
	wall.quad(p.call(A, e0, ca - WaterBanks.COPE_T), p.call(B, e0, cb - WaterBanks.COPE_T), p.call(B, rw, cb - WaterBanks.COPE_T),
		p.call(A, rw, ca - WaterBanks.COPE_T), Vector3.DOWN, 1.0, wa, tint * 0.6, ua, ub, ub, ua)
	wall.quad(p.call(A, e0, ca), p.call(B, e0, cb), p.call(B, e1, cb), p.call(A, e1, ca), Vector3.UP, 1.0, wa, tint, ua, ub, ub, ua)
	# the strip: flat at the coping top - 0.03, lifted where the baked ground beside a road stands higher
	var sa_w: float = A[4]
	var sb_w: float = B[4]
	var tow := side == int(r["tow"])
	var cuts: Array = [e1]
	if tow and float(r["gravel"]) > 0.0:
		cuts.append(rw + minf(float(r["gravel"]), minf(sa_w, sb_w) - 0.3))
	var ya: Array = []
	var yb: Array = []
	cuts.append(-1.0)        # (the outer edge: per frame)
	for ci in cuts.size():
		var ea: float = cuts[ci] if cuts[ci] >= 0.0 else rw + sa_w
		var eb: float = cuts[ci] if cuts[ci] >= 0.0 else rw + sb_w
		ya.append(maxf(ca - WaterBanks.STRIP_DROP, _tri_max(world, p.call(A, ea, 0.0)) + 0.02))
		yb.append(maxf(cb - WaterBanks.STRIP_DROP, _tri_max(world, p.call(B, eb, 0.0)) + 0.02))
	# back lip, from the strip up to the coping top
	if float(ya[0]) < ca - 0.005 or float(yb[0]) < cb - 0.005:
		wall.quad(p.call(A, e1, ya[0]), p.call(B, e1, yb[0]), p.call(B, e1, cb), p.call(A, e1, ca), out, 1.0, wa, tint, ua, ub, ub, ua)
	for ci in cuts.size() - 1:
		var lay := GRAVEL if (tow and ci == 0 and cuts.size() == 3) else GRASS
		var cl := Color(lay / 10.0, 0.0, 0.0)
		var ea0: float = cuts[ci]
		var eb0: float = cuts[ci]
		var ea1: float = cuts[ci + 1] if cuts[ci + 1] >= 0.0 else rw + sa_w
		var eb1: float = cuts[ci + 1] if cuts[ci + 1] >= 0.0 else rw + sb_w
		strip.quad(p.call(A, ea0, ya[ci]), p.call(B, eb0, yb[ci]), p.call(B, eb1, yb[ci + 1]), p.call(A, ea1, ya[ci + 1]),
			Vector3.UP, 0.0, wa, cl)
	# skirt down from the outer edge
	var la: float = ya[-1]
	var lb: float = yb[-1]
	strip.quad(p.call(A, rw + sa_w, wa - SKIRT), p.call(B, rw + sb_w, wb - SKIRT), p.call(B, rw + sb_w, lb), p.call(A, rw + sa_w, la),
		out, 0.0, wa, Color(GRASS / 10.0, 0.0, 0.0))
	_apron(ctx, r, side, k, sa, sb, la, lb)

## The apron beside one section (see APRON_TO): rows along the section, APRON_CUTS + 1 vertices across each from the
## strip's edge (no higher than the strip there) to APRON_TO; each quad drawn where the ground under it dips.
static func _apron(ctx: Dictionary, r: Dictionary, side: int, k: int, sa: float, sb: float, la: float, lb: float) -> void:
	var world = ctx["world"]
	var rw: float = r["rw"]
	var far := rw + APRON_TO
	var sg := 1.0 if side == 0 else -1.0
	var arms: Array = r["arms"]
	var near: Array = arms[mini(k, arms.size() - 1)]
	var na := maxi(1, ceili((sb - sa) / APRON_STEP))
	var rows: Array = []                  # per row: [PackedVector3Array, PackedFloat32Array need] or null
	for ia in na + 1:
		var u := float(ia) / na
		var F := _at(r, side, k, lerpf(sa, sb, u))
		var e0: float = rw + float(F[4])
		if far - e0 < 0.3:
			rows.append(null)
			continue
		var c: Vector2 = F[0]
		var m: Vector2 = F[1]
		var vs := PackedVector3Array()
		var nd := PackedFloat32Array()
		var top := lerpf(la, lb, u)        # the strip's edge
		var off := 0.0                     # the strip's edge above the dry ground there: eased out across the apron
		for ic in APRON_CUTS + 1:
			var e := lerpf(e0, far, float(ic) / APRON_CUTS)
			var q := c + m * e * sg
			var yd := _h_at(ctx, q.x, q.y, true)
			var yb := _h_at(ctx, q.x, q.y, false)
			if is_nan(yd) or is_nan(yb):
				rows.append(null)
				vs = PackedVector3Array()
				break
			var y := yd + APRON_LIFT
			var need := yd - yb
			if world.on_road(q.x, q.y, 0.0) or (not near.is_empty() and world.on_arms(near, q.x, q.y)):
				y = yd - APRON_ROAD
				need = 0.0
			else:
				if ic == 0:
					off = maxf(0.0, top - y)
				var f := off * (1.0 - float(ic) / APRON_CUTS)
				y += f
				need = maxf(need, f)
			if ic == 0:
				# flush with the strip's edge (on a road too: the skirt below it would show), sloping away from it
				need = maxf(need, top - yb)
				y = top
			vs.append(Vector3(q.x, y, q.y))
			nd.append(need)
		if not vs.is_empty():
			rows.append([vs, nd])
	var buf := _buf(ctx, (_at(r, side, k, (sa + sb) * 0.5)[0] as Vector2), "strip")
	var w: float = r["W"][k]
	var cl := Color(GRASS / 10.0, 0.0, 0.0)
	for ia in na:
		if rows[ia] == null or rows[ia + 1] == null:
			continue
		var r0: PackedVector3Array = rows[ia][0]
		var r1: PackedVector3Array = rows[ia + 1][0]
		var n0: PackedFloat32Array = rows[ia][1]
		var n1: PackedFloat32Array = rows[ia + 1][1]
		for ic in APRON_CUTS:
			if maxf(maxf(n0[ic], n0[ic + 1]), maxf(n1[ic], n1[ic + 1])) < APRON_NEED:
				continue
			var a := r0[ic]
			var b := r1[ic]
			var cc := r1[ic + 1]
			var d := r0[ic + 1]
			var nrm := (cc - a).cross(d - b)
			if nrm.y < 0.0:
				nrm = -nrm
			nrm = nrm.normalized() if nrm.length_squared() > 1e-10 else Vector3.UP
			buf.quad(a, b, cc, d, nrm, 0.0, w, cl)
			ctx["aprons"] = int(ctx["aprons"]) + 1

## The baked (dry: without the water's ceiling) terrain height at (x, z), bilinear over the 2 m texels; NAN off the tiles.
static func _h_at(ctx: Dictionary, x: float, z: float, dry: bool) -> float:
	var world = ctx["world"]
	var ts: float = ctx["ts"]
	var ij := Vector2i(floori(x / ts), floori(z / ts))
	var hc: Dictionary = ctx["hc"]
	var key := [ij, dry]
	if not hc.has(key):
		var h := PackedFloat32Array()
		if world.tile_exists(ij):
			h = world.load_tile_heights(ij)
			if dry and h.size() == world.hi_n * world.hi_n:
				h = world.banks.dry_heights(ij, h)
		hc[key] = h
	var hh: PackedFloat32Array = hc[key]
	var nn: int = world.hi_n
	if hh.size() != nn * nn:
		return NAN
	return WorldData._bilinear(hh, nn, nn, (x - ij.x * ts) / world.hi_res, (z - ij.y * ts) / world.hi_res)

## The highest of the three LOD 0 terrain vertices of the triangle under (x, z) (the baked, edited heights).
static func _tri_max(world, q: Vector3) -> float:
	var ts: float = world.tile_size
	var ij := Vector2i(floori(q.x / ts), floori(q.z / ts))
	if not world.tile_exists(ij):
		return -INF
	var h: PackedFloat32Array = world.load_tile_heights(ij)
	var nn: int = world.hi_n
	if h.size() != nn * nn:
		return -INF
	var fx: float = (q.x - ij.x * ts) / world.hi_res
	var fz: float = (q.z - ij.y * ts) / world.hi_res
	var i := clampi(floori(fx), 0, nn - 2)
	var j := clampi(floori(fz), 0, nn - 2)
	var u := fx - i
	var v := fz - j
	var a := h[j * nn + i]
	var b := h[j * nn + i + 1]
	var c := h[(j + 1) * nn + i]
	var d := h[(j + 1) * nn + i + 1]
	return maxf(maxf(a, b), c) if u + v <= 1.0 else maxf(maxf(b, d), c)

## A cap closing the section where a wall piece stops (dir -1: the piece runs on after s; +1: it ended at s).
static func _cap(ctx: Dictionary, r: Dictionary, side: int, s: float, dir: float) -> void:
	var cum: PackedFloat32Array = r["cum"]
	var k := clampi(cum.bsearch(s, true) - 1, 0, cum.size() - 2)
	var F := _at(r, side, k, s)
	var sg := 1.0 if side == 0 else -1.0
	var d: Vector2 = r["D"][k]
	var nrm := Vector3(d.x * dir, 0.0, d.y * dir)
	var rw: float = r["rw"]
	var cope: float = r["cope"]
	var w: float = F[2]
	var c: float = F[3]
	var sw: float = F[4]
	var cen: Vector2 = F[0]
	var m: Vector2 = F[1]
	var off := Vector3(d.x, 0.0, d.y) * dir * 0.003
	var p := func(e: float, y: float) -> Vector3:
		return Vector3(cen.x + m.x * e * sg, y, cen.y + m.y * e * sg) + off
	var wall := _buf(ctx, cen, ctx["wall"])
	var strip := _buf(ctx, cen, "strip")
	var bot := w - float(r["bed"]) - 0.3
	var bot1 := lerpf(bot, w - SKIRT, cope / sw)
	wall.quad(p.call(rw, bot), p.call(rw + cope, bot1), p.call(rw + cope, c - WaterBanks.COPE_T), p.call(rw, c - WaterBanks.COPE_T),
		nrm, 0.0, w, Color.WHITE, Vector2(rw, bot), Vector2(rw + cope, bot1), Vector2(rw + cope, c - 0.15), Vector2(rw, c - 0.15))
	wall.quad(p.call(rw - WaterBanks.COPE_OVER, c - WaterBanks.COPE_T), p.call(rw + cope, c - WaterBanks.COPE_T), p.call(rw + cope, c),
		p.call(rw - WaterBanks.COPE_OVER, c), nrm, 1.0, w, ctx["tint"])
	strip.quad(p.call(rw + cope, bot1), p.call(rw + sw, w - SKIRT), p.call(rw + sw, c - WaterBanks.STRIP_DROP),
		p.call(rw + cope, c - WaterBanks.STRIP_DROP), nrm, 0.0, w, Color(GRASS / 10.0, 0.0, 0.0))

## A box end (END_FREE): an end wall across the water with coping, the strip wrapped round it as an end deck.
static func _box_end(ctx: Dictionary, r: Dictionary, e: int) -> void:
	var P: PackedVector2Array = r["P"]
	var D: PackedVector2Array = r["D"]
	var last := P.size() - 1
	var at: Vector2 = P[0] if e == 0 else P[last]
	var u: Vector2 = -D[0] if e == 0 else D[last - 1]        # out of the water
	var lat := Vector2(-u.y, u.x)
	var rw: float = r["rw"]
	var cope: float = r["cope"]
	var vi := 0 if e == 0 else last
	var w: float = r["W"][vi]
	var c := maxf(float(r["C"][0][vi]), float(r["C"][1][vi]))
	var sw: float = r["sout"]
	var bed: float = r["bed"]
	var tint: Color = ctx["tint"]
	var wall := _buf(ctx, at, ctx["wall"])
	var strip := _buf(ctx, at, "strip")
	var p := func(al: float, l: float, y: float) -> Vector3:
		return Vector3(at.x + u.x * al + lat.x * l, y, at.y + u.y * al + lat.y * l)
	var into := Vector3(-u.x, 0.0, -u.y)
	var ct := c - WaterBanks.COPE_T
	var y_top := c + 0.003
	wall.quad(p.call(0.0, -rw, w - bed - 0.3), p.call(0.0, rw, w - bed - 0.3), p.call(0.0, rw, ct), p.call(0.0, -rw, ct), into, 0.0, w,
		Color.WHITE, Vector2(-rw, w - bed - 0.3), Vector2(rw, w - bed - 0.3), Vector2(rw, ct), Vector2(-rw, ct))
	var o := -WaterBanks.COPE_OVER
	wall.quad(p.call(o, -rw - cope, ct), p.call(o, rw + cope, ct), p.call(o, rw + cope, y_top), p.call(o, -rw - cope, y_top), into, 1.0, w,
		tint, Vector2(-rw, 0), Vector2(rw, 0), Vector2(rw, 0), Vector2(-rw, 0))
	wall.quad(p.call(o, -rw, ct), p.call(o, rw, ct), p.call(0.0, rw, ct), p.call(0.0, -rw, ct), Vector3.DOWN, 1.0, w, tint * 0.6)
	wall.quad(p.call(o, -rw - cope, y_top), p.call(o, rw + cope, y_top), p.call(cope, rw + cope, y_top), p.call(cope, -rw - cope, y_top),
		Vector3.UP, 1.0, w, tint, Vector2(-rw - cope, 0), Vector2(rw + cope, 0), Vector2(rw + cope, 0), Vector2(-rw - cope, 0))
	var ys := c - WaterBanks.STRIP_DROP
	var cl := Color(GRASS / 10.0, 0.0, 0.0)
	wall.quad(p.call(cope, -rw - cope, ys), p.call(cope, rw + cope, ys), p.call(cope, rw + cope, y_top), p.call(cope, -rw - cope, y_top),
		Vector3(u.x, 0.0, u.y), 1.0, w, tint)
	strip.quad(p.call(cope, -rw - sw, ys), p.call(cope, rw + sw, ys), p.call(sw, rw + sw, ys), p.call(sw, -rw - sw, ys), Vector3.UP, 0.0, w, cl)
	for sgn in [-1.0, 1.0]:
		strip.quad(p.call(0.0, sgn * (rw + cope), ys), p.call(cope, sgn * (rw + cope), ys), p.call(cope, sgn * (rw + sw), ys),
			p.call(0.0, sgn * (rw + sw), ys), Vector3.UP, 0.0, w, cl)
		strip.quad(p.call(0.0, sgn * (rw + sw), w - SKIRT), p.call(sw, sgn * (rw + sw), w - SKIRT), p.call(sw, sgn * (rw + sw), ys),
			p.call(0.0, sgn * (rw + sw), ys), Vector3(lat.x * sgn, 0.0, lat.y * sgn), 0.0, w, cl)
	strip.quad(p.call(sw, -rw - sw, w - SKIRT), p.call(sw, rw + sw, w - SKIRT), p.call(sw, rw + sw, ys), p.call(sw, -rw - sw, ys),
		Vector3(u.x, 0.0, u.y), 0.0, w, cl)

static var _mat_cache := {}

## wall0 red brick, wall1 blue engineering brick (both with the coping and mouth parts), strip.
static func _materials(tex) -> Dictionary:
	if not _mat_cache.is_empty():
		return _mat_cache
	var path := Settings.assets_dir().path_join("textures/house_kit/wall_1.png")
	var bimg: Image = Image.load_from_file(path) if FileAccess.file_exists(path) else null
	if bimg == null:
		bimg = Image.create(4, 4, false, Image.FORMAT_RGB8)
		bimg.fill(Color("8e4a3a"))
	bimg.generate_mipmaps()
	var red := ShaderMaterial.new()
	red.shader = WALL_SHADER
	red.set_shader_parameter("brick_tex", ImageTexture.create_from_image(bimg))
	red.set_shader_parameter("noise_tex", tex.noise)
	red.set_shader_parameter("blue", 0.0)
	var blue: ShaderMaterial = red.duplicate()
	blue.set_shader_parameter("blue", 1.0)
	var strip: Material
	if tex.has_albedo:
		var sm := ShaderMaterial.new()
		sm.shader = STRIP_SHADER
		sm.set_shader_parameter("grass_tex", tex.albedo_array)
		sm.set_shader_parameter("noise_tex", tex.noise)
		var gt: Color = SharedTextures.LAYER_TEXTURE_TINT[0]
		sm.set_shader_parameter("grass_tint", Vector3(gt.r, gt.g, gt.b))
		strip = sm
	else:
		var st := StandardMaterial3D.new()
		st.albedo_color = Color(0.30, 0.37, 0.16)
		strip = st
	_mat_cache = {"wall0": red, "wall1": blue, "strip": strip}
	return _mat_cache
