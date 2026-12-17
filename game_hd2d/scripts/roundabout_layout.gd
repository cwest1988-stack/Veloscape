## Roundabout layout (owner's rules, 2 Dec 2026: docs/roundabout_rules.md). The ONE place where a
## roundabout's sizes, the roads that join it, the gaps in its outer edge line, its splitters and the
## line its hedges / fences follow are worked out, from the ring alone (WorldData.rings() entry).
## The same file is in game/scripts and game_hd2d/scripts: keep the two identical.
## Use via preload (no class_name).
extends RefCounted

const MINI_R_OUT := 14.5     # m: outer radius at or under this = mini roundabout (UK ICD <= 29 m)
const MINI_ISLAND := 6.0     # m: or an island that would be smaller than this
const VERGE := 2.35          # m from the outer edge (or a road's edge) back to the boundary's middle
const EDGE_IN := 0.25        # m: the outer edge line's middle, inside the outer circle
const EDGE_W := 0.10         # m: edge line width (real paint: the same at every size)
const MOUTH_PAD := 0.45      # m: the edge line stops this far short of a road's edge
const SPLIT_GAP := 0.9       # m from the outer circle to the splitter's wide end
const FILLET := 3.5          # m: the boundary's bell-mouth round each corner
const ARM_MERGE := deg_to_rad(28.0)   # roads closer than this round the ring are one road (out-and-back legs)

## Outer radius (the edge of the circulating carriageway).
static func r_out(circ: Dictionary) -> float:
	return float(circ["r"]) + float(circ["hw"])

static func is_mini(circ: Dictionary) -> bool:
	return r_out(circ) <= MINI_R_OUT or (float(circ["r"]) - float(circ["hw"]) - 0.3) < MINI_ISLAND

## Rule 2: the carriageway round the ring is clamp(0.4 R, 4.5, 8) wide; the island fills the rest, but
## never reaches over the road the rider is drawn on (r - hw).
static func island_r(circ: Dictionary) -> float:
	var R := r_out(circ)
	if is_mini(circ):
		return clampf(0.15 * R, 1.0, 2.0)          # the painted disc
	var cw := clampf(0.4 * R, 4.5, 8.0)
	return maxf(minf(R - cw, float(circ["r"]) - float(circ["hw"]) - 0.3), 1.0)

## Rule 4: a splitter's length and its width at the ring end, from R - and scaled to the road (owner,
## 2 Dec 2026: "scale road markings to fit"): each lane beside it keeps LANE_MIN, so on an ordinary
## two-lane road it is narrow (and painted when too narrow to kerb, under KERB_MIN), never under SPLIT_MIN.
const LANE_MIN := 2.5
const SPLIT_MIN := 0.5
const KERB_MIN := 0.9
static func splitter_size(circ: Dictionary, road_hw: float) -> Vector2:
	var R := r_out(circ)
	var w := minf(clampf(0.12 * R, 0.6, 2.5), maxf(SPLIT_MIN, 2.0 * road_hw - 2.0 * LANE_MIN))
	return Vector2(clampf(0.6 * R, 3.0, 12.0), w)

## Splitter half width at fraction f (0 = ring end, 1 = point) along it.
static func splitter_half(w: float, f: float) -> float:
	return maxf(0.5 * w * pow(clampf(1.0 - f, 0.0, 1.0), 0.8), 0.06 * (1.0 - f))

## How far past the ring a route road is followed out (m along the road).
const ARM_OUT := 34.0

## Every road that joins the ring, sorted by angle round it (angle increasing = the way traffic goes
## round, clockwise from above). Each: {ang, hw, legs: [leg...], side_arm: bool, s_far: [..]}, where a
## leg is {pts: PackedVector3Array centre line from the outer circle outwards (every ~1 m), hw,
## kind: "in" | "out" | "side", s_out (route s at the outer circle, route legs), dir (+1 in / -1 out)}.
## An out-and-back roundabout's way in and way out on the same road are ONE road with two legs.
static func arms(world, circ: Dictionary) -> Array:
	var c: Vector3 = circ["c"]
	var C := Vector2(c.x, c.z)
	var R := r_out(circ)
	var legs: Array = []
	for ps in circ["passes"]:
		for e in [[float(ps["s0"]), 1.0, "in", float(ps["a"])], [float(ps["s1"]), -1.0, "out", float(ps["b"])]]:
			var s_out := outer_s(world, circ, float(e[0]), float(e[1]))
			var pts := PackedVector3Array()
			var hws := PackedFloat32Array()
			var d := 0.0
			while d <= ARM_OUT:
				var s := s_out - float(e[1]) * d
				if s < 0.0 or s > world.length:
					break
				var po: Dictionary = world.pose_at(s)
				pts.append(po["pos"])
				hws.append(float(po["half_width"]))
				d += 1.0
			if pts.size() < 3:
				continue
			# where the builder's own roadside starts again (it leaves 8 m past the redrawn stretch bare)
			var s_far := (minf(float(e[3]), float(e[0])) - 9.0) if float(e[1]) > 0.0 else (maxf(float(e[3]), float(e[0])) + 9.0)
			legs.append({"pts": pts, "hws": hws, "hw": hws[0], "kind": e[2], "s_out": s_out, "dir": float(e[1]),
				"s_far": s_far, "ang": (Vector2(pts[2].x, pts[2].z) - C).angle()})
	for arm in world.junction_arms:
		var pts := _side_arm_line(world, arm, C, R)
		if pts.size() < 3:
			continue
		legs.append({"pts": pts, "hws": PackedFloat32Array(), "hw": float(arm["hw"]), "kind": "side", "s_out": -1.0,
			"dir": 0.0, "s_far": -1.0, "ang": (Vector2(pts[1].x, pts[1].z) - C).angle(), "arm": arm,
			"edges": _side_arm_edges(world, arm, C, R)})
	# Join legs that are the same road (the way in and out of an out-and-back roundabout, a turning
	# loop's way in and way back, a second pass, a side road that is also the route).
	var out: Array = []
	for lg in legs:
		var hit := -1
		for k in out.size():
			if absf(wrapf(float(out[k]["ang"]) - float(lg["ang"]), -PI, PI)) < ARM_MERGE:
				hit = k
				break
		if hit < 0:
			out.append({"ang": float(lg["ang"]), "legs": [lg]})
		else:
			var a: Dictionary = out[hit]
			var same := false
			for o in a["legs"]:
				var p0: Vector3 = (o["pts"] as PackedVector3Array)[mini(6, (o["pts"] as PackedVector3Array).size() - 1)]
				var p1: Vector3 = (lg["pts"] as PackedVector3Array)[mini(6, (lg["pts"] as PackedVector3Array).size() - 1)]
				if Vector2(p0.x, p0.z).distance_to(Vector2(p1.x, p1.z)) < 1.6:
					same = true
			if same:
				# keep the route's leg over a side road's copy of the same road, and a way in over a way back
				var keep_new: bool = (a["legs"][0]["kind"] == "side" and lg["kind"] != "side")
				if keep_new:
					a["legs"] = [lg]
					a["ang"] = float(lg["ang"])
			else:
				(a["legs"] as Array).append(lg)
	for a in out:
		var lgs: Array = a["legs"]
		var hw := 0.0
		for lg in lgs:
			hw = maxf(hw, float(lg["hw"]))
		a["hw"] = hw
		a["split_legs"] = lgs.size() >= 2      # the lanes part before the ring: the island between is the splitter
		a["span"] = _mouth_span(circ, lgs)
	out.sort_custom(func(x, y): return float(x["ang"]) < float(y["ang"]))
	return out

## The route distance where the road crosses the outer circle, walking out of the ring from s_ring
## (dir +1: the way in, so walk back; -1: the way out, walk on).
static func outer_s(world, circ: Dictionary, s_ring: float, dir: float) -> float:
	var c: Vector3 = circ["c"]
	var C := Vector2(c.x, c.z)
	var R := r_out(circ)
	var s := s_ring
	for _i in 120:
		var p: Vector3 = world.pose_at(clampf(s, 0.0, world.length))["pos"]
		if Vector2(p.x, p.z).distance_to(C) >= R:
			return s
		s -= dir * 0.4
		if s <= 0.0 or s >= world.length:
			break
	return clampf(s, 0.0, world.length)

## A side road's centre line from the outer circle outwards (every ~1 m), or empty if it doesn't join.
static func _side_arm_line(world, arm: Dictionary, C: Vector2, R: float) -> PackedVector3Array:
	var rows := int(arm.get("rows", 0))
	var cols: int = world.junction_cols
	var stride: int = world.junction_stride
	var base := int(arm["offset"]) * stride
	if rows < 2:
		return PackedVector3Array()
	var line: Array = []
	for r in rows:
		var o := base + (r * cols + cols / 2) * stride
		line.append(Vector3(world.junction_verts[o], world.junction_verts[o + 1], world.junction_verts[o + 2]))
	var d0 := Vector2(line[0].x, line[0].z).distance_to(C)
	var d1 := Vector2(line[line.size() - 1].x, line[line.size() - 1].z).distance_to(C)
	if minf(d0, d1) > R + 10.0:
		return PackedVector3Array()
	if d1 < d0:
		line.reverse()
	var out := PackedVector3Array()
	var started := false
	for k in line.size() - 1:
		var a: Vector3 = line[k]
		var b: Vector3 = line[k + 1]
		var da := Vector2(a.x, a.z).distance_to(C)
		var db := Vector2(b.x, b.z).distance_to(C)
		if not started:
			if db < R:
				continue
			var t := clampf((R - da) / maxf(db - da, 1e-4), 0.0, 1.0) if da < R else 0.0
			out.append(a.lerp(b, t))
			started = true
		var seg := a.distance_to(b)
		var n := maxi(1, int(ceil(seg)))
		for q in n:
			out.append(a.lerp(b, float(q + 1) / n))
		if out.size() > int(ARM_OUT):
			break
	return out

## A side road's tarmac vertices near the outer circle (its mouth flares wider than its half width).
static func _side_arm_edges(world, arm: Dictionary, C: Vector2, R: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var rows := int(arm.get("rows", 0))
	var cols: int = world.junction_cols
	var stride: int = world.junction_stride
	var base := int(arm["offset"]) * stride
	for r in rows:
		for k in cols:
			var o := base + (r * cols + k) * stride
			if stride > 7 and world.junction_verts[o + 7] > 0.5:
				continue                                   # verge skirt, not tarmac
			var p := Vector2(world.junction_verts[o], world.junction_verts[o + 2])
			var d := p.distance_to(C)
			if d >= R - 0.5 and d <= R + 1.5:
				out.append(p)
	return out

## [lowest, highest] angle (about the centre) the road's tarmac takes up on the outer circle.
static func _mouth_span(circ: Dictionary, lgs: Array) -> Vector2:
	var c: Vector3 = circ["c"]
	var C := Vector2(c.x, c.z)
	var R := r_out(circ)
	var a0 := float(lgs[0]["ang"])
	var lo := 1e9
	var hi := -1e9
	for lg in lgs:
		var pts: PackedVector3Array = lg["pts"]
		var p := Vector2(pts[0].x, pts[0].z)
		var u := (Vector2(pts[1].x, pts[1].z) - p).normalized()
		var n := Vector2(-u.y, u.x)
		for sd: float in [-1.0, 1.0]:
			var e := p + n * sd * (float(lg["hw"]) + MOUTH_PAD)
			var da := wrapf((e - C).angle() - a0, -PI, PI)
			# a road's edge meets the circle a little wider than where it is at the circle's crossing
			da += sd * clampf(MOUTH_PAD / R, 0.0, 0.2)
			lo = minf(lo, da)
			hi = maxf(hi, da)
		if lg.has("edges"):
			for e: Vector2 in lg["edges"]:
				var de := wrapf((e - C).angle() - a0, -PI, PI)
				lo = minf(lo, de - MOUTH_PAD / R)
				hi = maxf(hi, de + MOUTH_PAD / R)
	return Vector2(a0 + lo, a0 + hi)

## Rule 1: the arcs (radians, increasing) of the outer edge line, between road mouths.
static func edge_arcs(arm_list: Array) -> Array:
	var out: Array = []
	var n := arm_list.size()
	if n == 0:
		return [Vector2(0.0, TAU)]
	for i in n:
		var a: Vector2 = arm_list[i]["span"]
		var b: Vector2 = arm_list[(i + 1) % n]["span"]
		var a1 := a.y
		var b0 := b.x
		while b0 <= a1:
			b0 += TAU
		if n == 1:
			b0 = a.x + TAU
		if b0 - a1 > 0.02:
			out.append(Vector2(a1, b0))
	return out

## A road's boundary line on one side (sd +1 = the side towards increasing angle), from the corner
## outwards: [Vector2 ...] at the road's edge + VERGE. For a road with two legs, the outer leg's edge.
static func boundary_line(circ: Dictionary, arm: Dictionary, sd: float, world = null) -> PackedVector2Array:
	var c: Vector3 = circ["c"]
	var C := Vector2(c.x, c.z)
	var best: Dictionary = {}
	var best_a := -1e9
	for lg in arm["legs"]:
		var da := wrapf(float(lg["ang"]) - float(arm["ang"]), -PI, PI) * sd
		if da > best_a:
			best_a = da
			best = lg
	var pts: PackedVector3Array = best["pts"]
	var hws: PackedFloat32Array = best["hws"]
	var out := PackedVector2Array()
	for k in pts.size():
		var p := Vector2(pts[k].x, pts[k].z)
		var q := Vector2(pts[mini(k + 1, pts.size() - 1)].x, pts[mini(k + 1, pts.size() - 1)].z)
		if k == pts.size() - 1:
			q = p + (p - Vector2(pts[k - 1].x, pts[k - 1].z))
		var u := (q - p).normalized()
		var hw := float(hws[k]) if k < hws.size() else float(best["hw"])
		out.append(p + Vector2(-u.y, u.x) * sd * (hw + VERGE))
	# followed out to where the builder's roadside starts again (route roads) or 6 m (side roads)
	var reach := VERGE + 6.0
	if world != null and float(best["s_far"]) >= 0.0:
		reach = absf(float(best["s_far"]) - float(best["s_out"]))
	var keep := PackedVector2Array()
	var run := 0.0
	for k in out.size():
		if k > 0:
			run += out[k].distance_to(out[k - 1])
		keep.append(out[k])
		if run >= clampf(reach, 4.0, ARM_OUT):
			break
	return keep

## Rule 3: the boundary from road i round to road i + 1: out along road i's side, round the bell-mouth,
## along the circle, round the next bell-mouth and out along road i + 1. [Vector2 ...] (x, z).
static func boundary_run(circ: Dictionary, a: Dictionary, b: Dictionary, world = null) -> PackedVector2Array:
	var c: Vector3 = circ["c"]
	var C := Vector2(c.x, c.z)
	var Rb := r_out(circ) + VERGE
	var la := boundary_line(circ, a, 1.0, world)      # road i, its side towards road i + 1
	var lb := boundary_line(circ, b, -1.0, world)     # road i + 1, its side back towards road i
	var ca := _corner(la, C, Rb)
	var cb := _corner(lb, C, Rb)
	if ca.is_empty() or cb.is_empty():
		return PackedVector2Array()
	var ang_a := (ca["x"] as Vector2 - C).angle()
	var ang_b := (cb["x"] as Vector2 - C).angle()
	var span := wrapf(ang_b - ang_a, 0.0, TAU)
	var out := PackedVector2Array()
	# road i's line, from far out in to where the bell-mouth starts
	var ia: int = ca["i"]
	for k in range(la.size() - 1, ia, -1):
		out.append(la[k])
	var fil := FILLET / Rb
	if span < 2.0 * fil + 0.05:
		# the two roads' boundaries meet before they reach the circle: join them where they cross
		out.append(ca["x"])
		var ib0: int = cb["i"]
		for k in range(ib0 + 1, lb.size()):
			out.append(lb[k])
		return out
	_bezier(out, ca["p"], ca["x"], C + Vector2.from_angle(ang_a + fil) * Rb)
	var n := maxi(2, int(ceil((span - 2.0 * fil) * Rb / 1.6)))
	for k in range(1, n):
		out.append(C + Vector2.from_angle(ang_a + fil + (span - 2.0 * fil) * float(k) / n) * Rb)
	_bezier(out, C + Vector2.from_angle(ang_b - fil) * Rb, cb["x"], cb["p"])
	var ib: int = cb["i"]
	for k in range(ib + 1, lb.size()):
		out.append(lb[k])
	return out

## Where a boundary line meets the circle Rb: {"x": the crossing (the corner), "p": the point FILLET
## further out along the line, "i": that point's index}. {} if it never gets near the circle.
static func _corner(line: PackedVector2Array, C: Vector2, Rb: float) -> Dictionary:
	if line.size() < 2:
		return {}
	var x := line[0]
	var xi := 0
	var found := false
	for k in line.size() - 1:
		var da := line[k].distance_to(C)
		var db := line[k + 1].distance_to(C)
		if (da - Rb) * (db - Rb) <= 0.0:
			x = line[k].lerp(line[k + 1], clampf((Rb - da) / maxf(db - da, 1e-4) if absf(db - da) > 1e-4 else 0.0, 0.0, 1.0))
			xi = k
			found = true
			break
	if not found:
		# the line starts outside the circle (a wide road): stand the corner on the circle beside it
		x = C + (line[0] - C).normalized() * Rb
	var run := 0.0
	var pi := xi + 1
	var prev := x
	while pi < line.size() - 1:
		run += line[pi].distance_to(prev)
		prev = line[pi]
		if run >= FILLET:
			break
		pi += 1
	return {"x": x, "p": line[mini(pi, line.size() - 1)], "i": mini(pi, line.size() - 1)}

static func _bezier(out: PackedVector2Array, p0: Vector2, p1: Vector2, p2: Vector2) -> void:
	for k in 7:
		var t := float(k) / 6.0
		var m0 := p0.lerp(p1, t)
		var m1 := p1.lerp(p2, t)
		out.append(m0.lerp(m1, t))
