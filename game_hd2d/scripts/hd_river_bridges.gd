extends RefCounted
## Big road and railway bridges over water near the route (owner, 10 Dec 2026, on the Coast to Coast's last kilometres
## in Sunderland: "what bridge over the river is that meant to be?" -> the Monkwearmouth Railway Bridge and Wearmouth
## Bridge beside it, high iron / steel arches over the Wear gorge). From world.json "river_bridges" (builder
## river_bridges.py: mapped railway / main-road bridges crossing water within 400 m of the route; deck line with heights,
## width, the span over the water and its structure, stone piers over land).
##
## Each bridge: a deck slab along its line (steel / concrete sides, dark top), railings both sides; over the water span
## an ARCH (two ribs rising above the deck at its edges, hangers down to it, cross bracing at the top; railways also get
## diagonal lattice between the hangers, like a bowstring truss) or deep GIRDERS with piers standing in the water; stone
## piers and abutments (the pier granite, hd_pier.gd) on land. Built by water.gd (journeys: the section owning the
## bridge's middle draws it).

const DECK_T := 1.4           # deck slab depth, m
const RAIL_H := 1.1           # railings / parapet
const RIB_W := 1.1            # arch rib, across
const RIB_D := 1.7            # arch rib, depth
const RISE_K := 0.2           # arch rise / span
const HANGER_EVERY := 5.0
const BRACE_EVERY := 10.0
const GIRDER_D := 3.2         # girder depth under the deck over the water
const RIVER_PIER_EVERY := 55.0
const PIER_T := 3.0           # pier thickness along the bridge
const C_GREEN := Color(0.30, 0.48, 0.38)      # painted steel (Wearmouth Bridge)
const C_IRON := Color(0.30, 0.31, 0.34)       # dark painted iron (the railway bridge)
const C_CONCRETE := Color(0.72, 0.72, 0.70)
const C_TOP_ROAD := Color(0.20, 0.20, 0.22)
const C_TOP_RAIL := Color(0.38, 0.34, 0.30)
const C_STONE := Color(0.80, 0.74, 0.68)
const C_WHITE := Color(0.93, 0.94, 0.95)       # Northern Spire's spire, Keel Crossing's box
const C_TRUSS := Color(0.36, 0.40, 0.44)       # Queen Alexandra Bridge's grey steel
const C_CABLE := Color(0.85, 0.86, 0.88)
const TRUSS_PANEL := 7.0
const CABLE_EVERY := 9.0
const SPIRE_LEAN := 0.30      # the spire's lean back from the span, run per rise

const P := preload("res://scripts/hd_pier.gd")

static func build_into(parent: Node3D, world: WorldData) -> void:
	var list: Array = world.manifest.get("river_bridges", [])
	if list.is_empty():
		return
	P._materials()
	var n := 0
	for br in list:
		var pts: Array = br["pts"]
		if pts.size() < 2:
			continue
		var mid: Array = pts[pts.size() / 2]
		if not world.j_owner.is_empty() and not world.owns_xz(float(mid[0]), float(mid[1])):
			continue
		_bridge(parent, world, br)
		n += 1
	print("HD river bridges: %d of %d drawn here" % [n, list.size()])

static func _steel_col(br: Dictionary) -> Color:
	match str(br["structure"]):
		"truss":
			return C_TRUSS
		"box", "cable-stayed":
			return C_WHITE
		"viaduct":
			return C_CONCRETE
	if br["kind"] == "rail":
		return C_IRON
	return C_GREEN if br["structure"] == "arch" else C_CONCRETE

## How deep the deck is (its sides), m.
static func _deck_t(br: Dictionary) -> float:
	match str(br["structure"]):
		"box":
			return 3.0
		"viaduct":
			return 3.6
		"cable-stayed":
			return 2.4
	return DECK_T

## Concrete structures stand on concrete piers, the rest on stone.
static func _concrete(br: Dictionary) -> bool:
	return str(br["structure"]) in ["viaduct", "box", "cable-stayed"]

## A box from centre c along unit axes a (length 2*ha), s (2*hs), u (2*hu).
static func _box(st: SurfaceTool, c: Vector3, a: Vector3, s: Vector3, u: Vector3, ha: float, hs: float, hu: float, col: Color) -> void:
	var A := a * ha
	var S := s * hs
	var U := u * hu
	var v := [c - A - S - U, c + A - S - U, c + A + S - U, c - A + S - U,
			c - A - S + U, c + A - S + U, c + A + S + U, c - A + S + U]
	P._quad(st, v[4], v[5], v[6], v[7], col)   # top
	P._quad(st, v[3], v[2], v[1], v[0], col)   # bottom
	P._quad(st, v[0], v[1], v[5], v[4], col)
	P._quad(st, v[2], v[3], v[7], v[6], col)
	P._quad(st, v[1], v[2], v[6], v[5], col)
	P._quad(st, v[3], v[0], v[4], v[7], col)

## A box between two points (a member), cross-section w x d, d measured along `up`.
static func _member(st: SurfaceTool, p0: Vector3, p1: Vector3, w: float, d: float, col: Color, up := Vector3.UP) -> void:
	var L := p0.distance_to(p1)
	if L < 0.01:
		return
	var a := (p1 - p0) / L
	var s := a.cross(up)
	if s.length_squared() < 1e-6:
		s = a.cross(Vector3.RIGHT)
	s = s.normalized()
	var u := s.cross(a).normalized()
	_box(st, (p0 + p1) * 0.5, a, s, u, L * 0.5, w * 0.5, d * 0.5, col)

static func _bridge(parent: Node3D, world: WorldData, br: Dictionary) -> void:
	var raw: Array = br["pts"]
	var pts: Array[Vector3] = []
	for q in raw:
		pts.append(Vector3(float(q[0]), float(q[2]), float(q[1])))
	var n := pts.size()
	var dist := PackedFloat32Array()
	dist.resize(n)
	for i in range(1, n):
		dist[i] = dist[i - 1] + Vector2(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z).length()
	var hw := float(br["width"]) * 0.5
	var steel := _steel_col(br)
	var is_rail: bool = br["kind"] == "rail"
	var deck_t := _deck_t(br)
	var structure := str(br["structure"])
	var top_col := C_TOP_RAIL if is_rail else C_TOP_ROAD
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides: Array[Vector3] = []
	for i in n:
		var t := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)])
		t.y = 0.0
		t = t.normalized()
		sides.append(t.cross(Vector3.UP).normalized())
	# Deck: top, sides, underside, swept.
	for i in range(n - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var sa := sides[i] * hw
		var sb := sides[i + 1] * hw
		var dn := Vector3(0, -deck_t, 0)
		var sa_in := sa * (0.8 if deck_t > 2.0 else 1.0)    # deep decks: the box under it narrower than the top
		var sb_in := sb * (0.8 if deck_t > 2.0 else 1.0)
		if deck_t > 2.0:
			var ld := Vector3(0, -0.6, 0)
			P._quad(st, a + sa + ld, b + sb + ld, b - sb + ld, a - sa + ld, steel.darkened(0.3))   # the deck's overhang
			P._quad(st, a + sa, b + sb, b + sb + ld, a + sa + ld, steel.lightened(0.05))
			P._quad(st, a - sa + ld, b - sb + ld, b - sb, a - sa, steel.lightened(0.05))
			sa = sa_in
			sb = sb_in
		P._quad(st, a - sa_in.normalized() * hw, b - sb_in.normalized() * hw, b + sb_in.normalized() * hw, a + sa_in.normalized() * hw, top_col)
		P._quad(st, a + sa + dn, b + sb + dn, b - sb + dn, a - sa + dn, steel.darkened(0.25))
		P._quad(st, a + sa, b + sb, b + sb + dn, a + sa + dn, steel)
		P._quad(st, a - sa + dn, b - sb + dn, b - sb, a - sa, steel)
		# railings: a top rail and posts (a solid low parapet on railways)
		for sd in [-1.0, 1.0]:
			var ea: Vector3 = a + sides[i] * (hw - 0.15) * sd
			var eb: Vector3 = b + sides[i + 1] * (hw - 0.15) * sd
			if is_rail:
				P._quad(st, ea, eb, eb + Vector3(0, RAIL_H, 0), ea + Vector3(0, RAIL_H, 0), steel.lightened(0.08))
			else:
				_member(st, ea + Vector3(0, RAIL_H, 0), eb + Vector3(0, RAIL_H, 0), 0.12, 0.12, steel.lightened(0.15))
				_member(st, ea + Vector3(0, RAIL_H * 0.5, 0), eb + Vector3(0, RAIL_H * 0.5, 0), 0.06, 0.06, steel.lightened(0.15))
				_member(st, ea, ea + Vector3(0, RAIL_H, 0), 0.1, 0.1, steel.lightened(0.15), Vector3.FORWARD)
	# Over the water: arch or girders.
	var span: Array = br.get("arch", [0.0, 0.0])
	var s0 := float(span[0])
	var s1 := float(span[1])
	var water_y := float(br["water_y"])
	var stone := SurfaceTool.new()
	stone.begin(Mesh.PRIMITIVE_TRIANGLES)
	var conc := _concrete(br)
	var pst: SurfaceTool = st if conc else stone
	var pcol := C_CONCRETE if conc else C_STONE
	var pdrop := deck_t - DECK_T
	if s1 - s0 > 10.0:
		match structure:
			"arch":
				_arch(st, pts, dist, sides, hw, s0, s1, steel, is_rail)
			"truss":
				_truss(st, pts, dist, sides, hw, s0, s1, steel)
			"cable-stayed":
				_cable_stayed(st, world, pts, dist, sides, hw, s0, s1, float(br.get("pylon_s", s1)), deck_t)
			"girder":
				_girders(st, stone, world, pts, dist, sides, hw, s0, s1, water_y, steel)
			_:
				# viaduct / box: the deep deck is the girder; piers in the river only on a very long span
				var cnt := int((s1 - s0) / 110.0)
				for k in range(1, cnt + 1):
					_pier(pst, world, pts, dist, sides, hw, s0 + (s1 - s0) * float(k) / float(cnt + 1), water_y - 2.0, 1.2, pdrop, pcol)
		# abutments where the span meets the banks
		for s in [s0, s1]:
			_pier(pst, world, pts, dist, sides, hw, s, water_y, 1.6, pdrop, pcol)
	for q in br.get("piers", []):
		var s := _dist_of(pts, dist, Vector3(float(q[0]), 0, float(q[1])))
		_pier(pst, world, pts, dist, sides, hw, s, float(q[2]), 1.0, pdrop, pcol)
	_pier(pst, world, pts, dist, sides, hw, 1.5, -1e9, 1.0, pdrop, pcol)
	_pier(pst, world, pts, dist, sides, hw, dist[n - 1] - 1.5, -1e9, 1.0, pdrop, pcol)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = P._plain_mat
	mi.name = "RiverBridge_" + str(br.get("name", ""))
	parent.add_child(mi)
	var ms := MeshInstance3D.new()
	ms.mesh = stone.commit()
	ms.material_override = P._stone_mat
	parent.add_child(ms)

## Position, side vector and deck height at distance s along the bridge.
static func _at(pts: Array[Vector3], dist: PackedFloat32Array, sides: Array[Vector3], s: float) -> Array:
	var n := pts.size()
	var i := 0
	while i < n - 2 and dist[i + 1] < s:
		i += 1
	var seg := maxf(dist[i + 1] - dist[i], 1e-4)
	var f := clampf((s - dist[i]) / seg, 0.0, 1.0)
	return [pts[i].lerp(pts[i + 1], f), sides[i].lerp(sides[i + 1], f).normalized(), (pts[i + 1] - pts[i]).normalized()]

static func _dist_of(pts: Array[Vector3], dist: PackedFloat32Array, q: Vector3) -> float:
	var best := 1e18
	var bs := 0.0
	for i in pts.size():
		var d := Vector2(pts[i].x - q.x, pts[i].z - q.z).length_squared()
		if d < best:
			best = d
			bs = dist[i]
	return bs

static func _arch(st: SurfaceTool, pts: Array[Vector3], dist: PackedFloat32Array, sides: Array[Vector3], hw: float,
		s0: float, s1: float, col: Color, lattice: bool) -> void:
	var L := s1 - s0
	var rise := RISE_K * L
	var steps := maxi(12, int(L / 2.0))
	var inset := hw - RIB_W * 0.5
	for sd in [-1.0, 1.0]:
		var prev := Vector3.ZERO
		for k in steps + 1:
			var t := float(k) / float(steps)
			var r := _at(pts, dist, sides, s0 + L * t)
			var p: Vector3 = r[0] + (r[1] as Vector3) * inset * sd + Vector3(0, rise * 4.0 * t * (1.0 - t) + 0.2, 0)
			if k > 0:
				_member(st, prev, p, RIB_W, RIB_D, col, (r[1] as Vector3))
			prev = p
		# hangers (and lattice diagonals on a railway's bowstring)
		var h := HANGER_EVERY
		var last_top := Vector3.INF
		var last_foot := Vector3.INF
		while h < L - 1.0:
			var t := h / L
			var r := _at(pts, dist, sides, s0 + h)
			var foot: Vector3 = r[0] + (r[1] as Vector3) * inset * sd
			var top: Vector3 = foot + Vector3(0, rise * 4.0 * t * (1.0 - t) - RIB_D * 0.4, 0)
			if top.y - foot.y > 0.6:
				_member(st, foot, top, 0.22, 0.3, col.lightened(0.05), (r[1] as Vector3))
				if lattice and last_top != Vector3.INF:
					_member(st, last_foot, top, 0.18, 0.25, col.lightened(0.05), (r[1] as Vector3))
			last_top = top
			last_foot = foot
			h += HANGER_EVERY
	# cross bracing between the ribs near the crown, where there is headroom
	var b := BRACE_EVERY * 0.5
	while b < L:
		var t := b / L
		var y := rise * 4.0 * t * (1.0 - t)
		if y > 6.0:
			var r := _at(pts, dist, sides, s0 + b)
			var c: Vector3 = r[0] + Vector3(0, y + 0.2, 0)
			var sv: Vector3 = r[1]
			_member(st, c - sv * inset, c + sv * inset, 0.6, 0.8, col, r[2] as Vector3)
		b += BRACE_EVERY

static func _girders(st: SurfaceTool, stone: SurfaceTool, world: WorldData, pts: Array[Vector3], dist: PackedFloat32Array,
		sides: Array[Vector3], hw: float, s0: float, s1: float, water_y: float, col: Color) -> void:
	# deep plate girders under the deck edges over the water, piers in the river every RIVER_PIER_EVERY
	var steps := maxi(4, int((s1 - s0) / 4.0))
	for sd in [-1.0, 1.0]:
		for k in steps:
			var ra := _at(pts, dist, sides, s0 + (s1 - s0) * float(k) / steps)
			var rb := _at(pts, dist, sides, s0 + (s1 - s0) * float(k + 1) / steps)
			var a: Vector3 = ra[0] + (ra[1] as Vector3) * (hw - 0.6) * sd + Vector3(0, -DECK_T, 0)
			var b: Vector3 = rb[0] + (rb[1] as Vector3) * (hw - 0.6) * sd + Vector3(0, -DECK_T, 0)
			var dn := Vector3(0, -GIRDER_D, 0)
			P._quad(st, a, b, b + dn, a + dn, col.darkened(0.1))
	var cnt := int((s1 - s0) / RIVER_PIER_EVERY)
	for k in range(1, cnt + 1):
		var s := s0 + (s1 - s0) * float(k) / float(cnt + 1)
		_pier(stone, world, pts, dist, sides, hw, s, water_y - 2.0, 1.0, GIRDER_D)

## A stone pier under the deck at distance s, down to `foot_y` (or the ground there, -1e9), `fat` x thickness.
static func _pier(stone: SurfaceTool, world: WorldData, pts: Array[Vector3], dist: PackedFloat32Array, sides: Array[Vector3],
		hw: float, s: float, foot_y: float, fat: float, extra_drop := 0.0, col := C_STONE) -> void:
	var r := _at(pts, dist, sides, s)
	var c: Vector3 = r[0]
	var ground := world.height_at(c.x, c.z)
	var foot := minf(ground, foot_y) if foot_y > -1e8 else ground
	foot -= 2.0
	var top := c.y - DECK_T - extra_drop
	if top - foot < 0.5:
		return
	var a := (r[2] as Vector3)
	a.y = 0.0
	a = a.normalized()
	var sv: Vector3 = r[1]
	_box(stone, Vector3(c.x, (top + foot) * 0.5, c.z), a, sv, Vector3.UP, PIER_T * 0.5 * fat, hw + 0.4, (top - foot) * 0.5, col)

## A through truss over the span (Queen Alexandra Bridge): two side trusses above the deck edges - bottom and top chords,
## verticals and alternating diagonals every TRUSS_PANEL m, sloping end posts - with cross beams over the top.
static func _truss(st: SurfaceTool, pts: Array[Vector3], dist: PackedFloat32Array, sides: Array[Vector3], hw: float,
		s0: float, s1: float, col: Color) -> void:
	var L := s1 - s0
	var h := clampf(L * 0.11, 8.0, 14.0)
	var panels := maxi(3, int(round(L / TRUSS_PANEL)))
	var up := Vector3(0, h, 0)
	var inset := hw - 0.4
	var tops: Array = [[], []]
	for k in panels + 1:
		var r := _at(pts, dist, sides, s0 + L * float(k) / panels)
		for si in 2:
			var sd := -1.0 if si == 0 else 1.0
			var foot: Vector3 = r[0] + (r[1] as Vector3) * inset * sd + Vector3(0, 0.2, 0)
			(tops[si] as Array).append([foot, foot + up, r[1]])
	for si in 2:
		var row: Array = tops[si]
		for k in panels:
			var a: Array = row[k]
			var b: Array = row[k + 1]
			var sv: Vector3 = a[2]
			_member(st, a[0], b[0], 0.7, 0.9, col, sv)                      # bottom chord
			if k > 0 and k < panels - 1:
				_member(st, a[1], b[1], 0.7, 0.9, col, sv)                  # top chord
			if k == 0:
				_member(st, a[0], b[1], 0.7, 0.9, col, sv)                  # sloping end posts
			elif k == panels - 1:
				_member(st, a[1], b[0], 0.7, 0.9, col, sv)
			else:
				if k < panels / 2:
					_member(st, a[1], b[0], 0.4, 0.5, col.lightened(0.05), sv)
				else:
					_member(st, a[0], b[1], 0.4, 0.5, col.lightened(0.05), sv)
			if k > 0:
				_member(st, a[0], a[1], 0.45, 0.55, col, sv)                # verticals
	for k in range(1, panels):
		var l: Array = (tops[0] as Array)[k]
		var r2: Array = (tops[1] as Array)[k]
		_member(st, l[1], r2[1], 0.45, 0.6, col.darkened(0.1))             # cross beams over the top
		if k % 2 == 0 and k < panels - 1:
			var ln: Array = (tops[1] as Array)[k + 1]
			_member(st, l[1], ln[1], 0.2, 0.25, col.darkened(0.1))          # top bracing

## A cable-stayed span (Northern Spire): a white A-frame spire at pylon_s leaning back from the span, stays fanned
## from its upper part to both deck edges across the span, back stays down to the deck / ground behind it.
static func _cable_stayed(st: SurfaceTool, world: WorldData, pts: Array[Vector3], dist: PackedFloat32Array,
		sides: Array[Vector3], hw: float, s0: float, s1: float, ps: float, deck_t: float) -> void:
	var L := s1 - s0
	var away := 1.0 if absf(ps - s1) < absf(ps - s0) else -1.0    # along the bridge, away from the span
	var r := _at(pts, dist, sides, ps)
	var c: Vector3 = r[0]
	var sv: Vector3 = r[1]
	var along: Vector3 = (r[2] as Vector3)
	along.y = 0.0
	along = along.normalized() * away
	var h := clampf(L * 0.55, 40.0, 100.0)
	var top := c + Vector3(0, h, 0) + along * h * SPIRE_LEAN
	var ground := minf(world.height_at(c.x + sv.x * (hw + 2.0), c.z + sv.z * (hw + 2.0)),
			world.height_at(c.x - sv.x * (hw + 2.0), c.z - sv.z * (hw + 2.0))) - 2.0
	for sd in [-1.0, 1.0]:
		var foot: Vector3 = Vector3(c.x, ground, c.z) + sv * (hw + 1.8) * sd
		var knee: Vector3 = c + sv * (hw + 0.8) * sd + Vector3(0, -deck_t, 0) + along * deck_t * SPIRE_LEAN * 0.0
		_member(st, foot, knee, 2.6, 2.6, C_WHITE, along)
		_member(st, knee, top + Vector3(0, -h * 0.08, 0), 2.2, 2.2, C_WHITE, along)
	_member(st, top + Vector3(0, -h * 0.1, 0), top + Vector3(0, 6.0, 0) + along * 6.0 * SPIRE_LEAN, 1.6, 1.6, C_WHITE, along)
	_member(st, c + sv * (hw + 0.8) + Vector3(0, -deck_t - 0.5, 0), c - sv * (hw + 0.8) + Vector3(0, -deck_t - 0.5, 0), 1.6, 1.4, C_WHITE, along)
	# stays: anchored down the mast's upper 45%, fanned to the deck edges
	var n := maxi(4, int(L * 0.85 / CABLE_EVERY))
	for k in n:
		var f := float(k + 1) / float(n)
		var anchor := top.lerp(c, 0.08 + 0.37 * (1.0 - f))
		var ds := ps - away * (8.0 + (L * 0.88 - 8.0) * f)
		var back := ps + away * (6.0 + 4.0 * float(k))
		for sd in [-1.0, 1.0]:
			var rs := _at(pts, dist, sides, ds)
			var p: Vector3 = rs[0] + (rs[1] as Vector3) * (hw - 0.3) * sd
			_member(st, anchor + sv * 0.5 * sd, p, 0.14, 0.14, C_CABLE)
			if k % 2 == 0 and back > 0.0 and back < dist[dist.size() - 1]:
				var rb := _at(pts, dist, sides, back)
				var pb: Vector3 = rb[0] + (rb[1] as Vector3) * (hw - 0.3) * sd
				_member(st, anchor + sv * 0.5 * sd, pb, 0.16, 0.16, C_CABLE)
