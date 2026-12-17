extends RefCounted
## Square junction boxes (owner, 15 Nov 2026, with a diagram: "even if turning, this should be the
## layout of cross roads junction"). The builder (junctions.junction_boxes) lists, for each junction
## where the route turns at a mapped junction or meets signals, the roads that meet: a direction out
## from the centre, a half width, and `t` = how far out its kerbs are straight again. Every road is a
## straight carriageway from the centre; neighbouring roads meet at a kerb fillet of radius `kerb`.
## Inside the circle `r` this geometry replaces the route ribbon, the side roads' mouths and the
## pavements (road.gdshader / pavement.gdshader discard there): road.gd draws the tarmac and the
## corner pavements, street_xings.gd the stop / give-way lines, centre lines and signals.
## Use with preload (no class_name).
##
## Rebuilt 19 Nov 2026 (owner: "glitchy pavements covering roads"). What was wrong:
## - a kerb's side was chosen by a dot product that is exactly 0 for two roads straight through one
##   another (every T-junction on a straight road): the far kerb ran diagonally across the route, with
##   a pavement on it in towns and grass where the tarmac should have been. Sides now come from the
##   order of the roads round the centre;
## - a side road listed twice (the same road found twice by the builder) got a kerb across its own
##   mouth: doubles are dropped (roads());
## - where the route turns left at a box its real path is an 11 m curve that cuts inside the square
##   2 m corner, so the rider rode over the corner's kerb and pavement: the half of the road that is
##   ridden is now always tarmac (layout(): the corner blocks are cut back to it).
## road.gd, street_xings.gd and pave_check.gd all use layout().

const ARC_STEP := 0.45      # m between points on kerb fillets and on the circle across a mouth
const DOUBLE_DEG := 20.0    # a side road this close in direction to a road already in the box is that road again
const STRAIGHT_DEG := 14.0  # roads within this of straight through one another share one straight kerb
const STRIP_INNER := 0.45   # m across the centre line the ridden strip starts
const STRIP_EDGE := 0.04    # m inside the road's edge it ends (so a kerb on the edge is left alone)
const STRIP_PAD := 3.0      # m beyond the circle the strip is followed

## The box's roads in angle order: [{u: Vector2 (x, z), hw, t, route (-1 in, +1 out, 0 side road), arm, rank}].
## The route's own roads come first when doubles are looked for, so a side road never replaces them.
## With `world`, a side road points to where its own tarmac (the arm's mesh) crosses the box's circle:
## the builder's direction for it was the first few metres of its mouth, and a road that bends left the
## circle somewhere else (Demo Loop km 1.45: the box opened onto grass 60 degrees away from the road,
## which ran up to a kerb).
static func roads(b: Dictionary, world: WorldData = null) -> Array:
	var out: Array = []
	var lim := cos(deg_to_rad(DOUBLE_DEG))
	for own in [true, false]:
		for r in b["roads"]:
			if (int(r["route"]) != 0) != own:
				continue
			var u := Vector2(float(r["dx"]), float(r["dz"])).normalized()
			if world != null and not own and int(r["arm"]) >= 0:
				u = _arm_dir(world, int(r["arm"]), centre(b), float(b["r"]), u)
			var doubled := false
			for o in out:
				if u.dot(o["u"] as Vector2) > lim:
					doubled = true
					break
			if doubled:
				continue
			out.append({"u": u, "hw": float(r["hw"]), "t": float(r["t"]), "route": int(r["route"]),
				"arm": int(r["arm"]), "rank": float(r.get("rank", 4.0))})
	out.sort_custom(func(p, q): return (p["u"] as Vector2).angle() < (q["u"] as Vector2).angle())
	return out

static func centre(b: Dictionary) -> Vector2:
	return Vector2(float(b["x"]), float(b["z"]))

## Indices [i, j] of the two roads in `rd` that form the main road through the junction: the highest
## combined rank (the map's road classes: owner, 2 Dec 2026, "follow the real hierarchy of the roads"),
## then width, then the straighter pair. A main road that bends through the junction (an A-road turning
## at a T with a lane off its outside) is still the main road: the old rule only took pairs within ~40
## degrees of straight, and with none it made the A-road's own continuation give way.
static func major_pair(rd: Array) -> Array:
	var n := rd.size()
	if n < 3:
		return []
	var best: Array = []
	var best_score := -1e18
	for i in n:
		var ui: Vector2 = rd[i]["u"]
		var ri_rank := float(rd[i].get("rank", 4.0))
		var hwi := float(rd[i]["hw"])
		var rti := int(rd[i]["route"])
		for j in range(i + 1, n):
			var uj: Vector2 = rd[j]["u"]
			var dp := ui.dot(uj)
			if dp > 0.2:
				continue                  # under ~80 degrees apart: a fork, not one road through
			var rj_rank := float(rd[j].get("rank", 4.0))
			var hwj := float(rd[j]["hw"])
			var rtj := int(rd[j]["route"])
			var score := (ri_rank + rj_rank) * 100.0 + (hwi + hwj) * 10.0 + (-dp) * 20.0 + (1.0 if (rti != 0 or rtj != 0) else 0.0)
			if score > best_score:
				best_score = score
				best = [i, j]
	return best

## Direction from the box's centre C to where side road `ai`'s centre line crosses the circle R (or to
## its end, if it ends inside), else `fallback`.
static func _arm_dir(world: WorldData, ai: int, C: Vector2, R: float, fallback: Vector2) -> Vector2:
	if ai >= world.junction_arms.size():
		return fallback
	var arm: Dictionary = world.junction_arms[ai]
	var cols := world.junction_cols
	var st := world.junction_stride
	var rows := int(arm["rows"])
	var o := int(arm["offset"])
	if rows < 2 or cols < 3 or (o + rows * cols) * st > world.junction_verts.size():
		return fallback
	var prev := Vector2.ZERO
	var have := false
	for r in rows:
		var q := (o + r * cols + (cols >> 1)) * st
		var p := Vector2(world.junction_verts[q], world.junction_verts[q + 2])
		var d1 := p.distance_to(C)
		if d1 >= R:
			if have:
				var d0 := prev.distance_to(C)
				p = prev.lerp(p, clampf((R - d0) / maxf(d1 - d0, 1e-6), 0.0, 1.0))
			return (p - C).normalized() if p.distance_to(C) > 1.0 else fallback
		prev = p
		have = true
	return (prev - C).normalized() if have and prev.distance_to(C) > R * 0.5 else fallback

static func _intersect(p: Vector2, d: Vector2, q: Vector2, e: Vector2) -> Variant:
	var det := d.x * (-e.y) - (-e.x) * d.y
	if absf(det) < 1e-6:
		return null
	var w := q - p
	var a := (w.x * (-e.y) - (-e.x) * w.y) / det
	return p + d * a

## Kerb fillet of radius r between the rays A + d1 t and A + d2 t: {t1, t2, o (centre), pts (t1..t2)}.
static func _fillet(A: Vector2, d1: Vector2, d2: Vector2, r: float) -> Dictionary:
	var phi := acos(clampf(d1.dot(d2), -0.995, 0.995))
	var dt := r / tan(phi * 0.5)
	var t1 := A + d1 * dt
	var t2 := A + d2 * dt
	var o := A + (d1 + d2).normalized() * (r / sin(phi * 0.5))
	var a1 := (t1 - o).angle()
	var a2 := (t2 - o).angle()
	var da := wrapf(a2 - a1, -PI, PI)
	var m := maxi(2, int(absf(da) * r / ARC_STEP) + 1)
	var pts := PackedVector2Array()
	for k in m:
		var a := a1 + da * float(k) / float(m - 1)
		pts.append(o + Vector2(cos(a), sin(a)) * r)
	return {"t1": t1, "t2": t2, "o": o, "pts": pts}

## The corners between neighbouring roads, as the builder laid the box out (before layout() cuts them
## back to the ridden strip): {a, b (road indices in roads()), na, nb (each road's side facing the gap
## between them), ea, eb (their kerb lines at the circle), kerb (polyline ea .. fillet .. eb, going
## round by increasing angle), o (a point on the pavement side of the kerb)}.
## The gap from road k to the next one is taken going round by increasing angle, so each road's edge
## on the gap's side is its direction turned +90 degrees (road k) and -90 degrees (the next): no test
## that can come out either way. A gap of about 180 degrees is one straight kerb; a gap over 180
## degrees is the outside of a turn (the roads' far edges meeting at a near-square kerb).
static func corners(b: Dictionary, rd: Array = []) -> Array:
	var C := centre(b)
	var R := float(b["r"])
	var kr := float(b.get("kerb", 4.5))
	if rd.is_empty():
		rd = roads(b)
	var out: Array = []
	var n := rd.size()
	if n < 2:
		return out
	for k in n:
		var ra: Dictionary = rd[k]
		var rb: Dictionary = rd[(k + 1) % n]
		var ua: Vector2 = ra["u"]
		var ub: Vector2 = rb["u"]
		var gap := fposmod(ub.angle() - ua.angle(), TAU)
		var na := Vector2(-ua.y, ua.x)
		var nb := Vector2(ub.y, -ub.x)
		var hwa: float = ra["hw"]
		var hwb: float = rb["hw"]
		var la := sqrt(maxf(R * R - hwa * hwa, 1.0))
		var lb := sqrt(maxf(R * R - hwb * hwb, 1.0))
		var ea := C + ua * la + na * hwa
		var eb := C + ub * lb + nb * hwb
		var rec := {"a": k, "b": (k + 1) % n, "na": na, "nb": nb, "ea": ea, "eb": eb}
		if absf(gap - PI) < deg_to_rad(STRAIGHT_DEG):
			# Straight through: one straight kerb from road to road.
			rec["kerb"] = PackedVector2Array([ea, eb])
			rec["o"] = (ea + eb) * 0.5 + (na + nb).normalized() * 6.0
			rec["straight"] = true
			out.append(rec)
			continue
		var A = _intersect(C + na * hwa, ua, C + nb * hwb, ub)
		if A == null:
			continue
		var reflex := gap > PI
		var f := _fillet(A as Vector2, ua, ub, 0.6 if reflex else kr)
		# Roads at so shallow an angle that their kerbs only part beyond the circle: no corner here, the
		# tarmac runs on round the circle from one road to the other.
		if ((f["t1"] as Vector2) - C).dot(ua) > la - 0.05 or ((f["t2"] as Vector2) - C).dot(ub) > lb - 0.05:
			continue
		var kerb := PackedVector2Array([ea])
		kerb.append_array(f["pts"])
		kerb.append(eb)
		rec["kerb"] = kerb
		rec["o"] = ((A as Vector2) - (ua + ub).normalized() * 3.0) if reflex else (f["o"] as Vector2)
		out.append(rec)
	return out

## A side road's tarmac (its mesh's edge columns) from 3 m inside the circle R about C to 3 m outside.
static func _arm_strip(world: WorldData, ai: int, C: Vector2, R: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if ai >= world.junction_arms.size():
		return out
	var arm: Dictionary = world.junction_arms[ai]
	var cols := world.junction_cols
	var st := world.junction_stride
	var rows := int(arm["rows"])
	var o := int(arm["offset"])
	if rows < 2 or cols < 4 or (o + rows * cols) * st > world.junction_verts.size():
		return out
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	for r in rows:
		var qc := (o + r * cols + (cols >> 1)) * st
		var d := Vector2(world.junction_verts[qc], world.junction_verts[qc + 2]).distance_to(C)
		if d < R - 3.0:
			continue
		if d > R + 3.0:
			break
		var ql := (o + r * cols + 1) * st
		var qr := (o + r * cols + cols - 2) * st
		left.append(Vector2(world.junction_verts[ql], world.junction_verts[ql + 2]))
		right.append(Vector2(world.junction_verts[qr], world.junction_verts[qr + 2]))
	if left.size() < 2:
		return out
	right.reverse()
	left.append_array(right)
	return left

## Which side of the road is ridden: -1 the left (Britain and Ireland), +1 the right. The same rule as
## main.gd's keep_left; worked out here because the road is built before main sets the riding line.
static func ride_side(world: WorldData) -> float:
	var kl := world.origin_lat > 49.5 and world.origin_lat < 61.0 and world.origin_lon > -11.0 and world.origin_lon < 2.0
	return -1.0 if kl else 1.0

## The ridden half of the road through a box, one polygon per pass of the route through its circle:
## from STRIP_INNER across the centre line to the edge on the side that is ridden (less STRIP_EDGE),
## with the road ribbon's own edge geometry (road.gd _chunk: direction over +-2 samples). `full`: the
## whole width of the road instead (where the route runs straight through a box its roads in the box
## are one straight line, but the real road may bend a little: up to 1.5 m off by the circle, which put
## the far kerb and its pavement on the carriageway; where the route turns, the half that is not
## ridden is left to the box's square corner).
static func ride_strips(world: WorldData, b: Dictionary, side: float, full := false) -> Array:
	var C := centre(b)
	var lim := float(b["r"]) + STRIP_PAD
	var Rt := world.route
	var S := WorldData.ROUTE_STRIDE
	var out: Array = []
	var start := -1
	for i in world.route_n + 1:
		var inside := false
		if i < world.route_n:
			inside = Vector2(Rt[i * S] - C.x, Rt[i * S + 2] - C.y).length() < lim
		if inside and start < 0:
			start = i
		elif not inside and start >= 0:
			if i - start >= 2:
				var near := PackedVector2Array()
				var far := PackedVector2Array()
				for j in range(start, i):
					var ip := world._ridx(j - 2)
					var inx := world._ridx(j + 2)
					var fwd := Vector2(Rt[inx * S] - Rt[ip * S], Rt[inx * S + 2] - Rt[ip * S + 2]).normalized()
					var right := Vector2(-fwd.y, fwd.x)
					var c := Vector2(Rt[j * S], Rt[j * S + 2])
					var reach := maxf(Rt[j * S + 4] - STRIP_EDGE, 0.5)
					near.append(c - right * side * (reach if full else STRIP_INNER))
					far.append(c + right * side * reach)
				far.reverse()
				near.append_array(far)
				out.append(near)
			start = -1
	return out

static func _area(p: PackedVector2Array) -> float:
	var a := 0.0
	for k in p.size():
		var q := p[(k + 1) % p.size()]
		a += p[k].x * q.y - q.x * p[k].y
	return a * 0.5

static func _centroid(p: PackedVector2Array) -> Vector2:
	var a := 0.0
	var c := Vector2.ZERO
	for k in p.size():
		var q := p[(k + 1) % p.size()]
		var w := p[k].x * q.y - q.x * p[k].y
		a += w
		c += (p[k] + q) * w
	if absf(a) < 1e-9:
		return p[0] if p.size() > 0 else Vector2.ZERO
	return c / (3.0 * a)

## A corner cut back to the ridden strips: the block between its kerb and the circle, less the strips;
## each piece left becomes a corner again, its kerb = the piece's edge inside the circle (going round
## by increasing angle like the original). Untouched corners come back as they were.
static func _trim(C: Vector2, R: float, c: Dictionary, strips: Array) -> Array:
	var kerb: PackedVector2Array = c["kerb"]
	var block := PackedVector2Array(kerb)
	var a0 := (kerb[0] - C).angle()
	var a1 := (kerb[kerb.size() - 1] - C).angle()
	var back := fposmod(a1 - a0, TAU)
	var m := maxi(2, int(back * R / ARC_STEP))
	for j in range(1, m):
		var a := a1 - back * float(j) / float(m)
		block.append(C + Vector2(cos(a), sin(a)) * R)
	var touched := false
	for sp in strips:
		for piece in Geometry2D.intersect_polygons(block, sp):
			if absf(_area(piece)) > 0.03:
				touched = true
	if not touched:
		return [c]
	var way := signf(_area(block))
	var pieces: Array = [block]
	for sp in strips:
		var nxt: Array = []
		for pc in pieces:
			for res in Geometry2D.clip_polygons(pc, sp):
				# (the pieces come back in the clipper's own winding, whatever the block's was; a hole
				# would come back clockwise, and a strip never leaves one)
				if absf(_area(res)) > 0.3 and not Geometry2D.is_polygon_clockwise(res):
					nxt.append(res)
		pieces = nxt
	var out: Array = []
	for pc0 in pieces:
		var pc: PackedVector2Array = pc0
		if signf(_area(pc)) != way:
			pc.reverse()
		var n := pc.size()
		# the longest run of points inside the circle, with the point on the circle either side of it
		var best_len := 0
		var best_at := -1
		for k in n:
			if pc[k].distance_to(C) < R - 0.03 and pc[posmod(k - 1, n)].distance_to(C) >= R - 0.03:
				var cnt := 0
				while cnt < n and pc[(k + cnt) % n].distance_to(C) < R - 0.03:
					cnt += 1
				if cnt > best_len:
					best_len = cnt
					best_at = k
		if best_at < 0:
			continue
		var run := PackedVector2Array()
		for q in range(-1, best_len + 1):
			var p := pc[posmod(best_at + q, n)]
			if run.is_empty() or run[run.size() - 1].distance_to(p) > 0.02:
				run.append(p)
		if run.size() < 2:
			continue
		var o: Vector2 = c["o"]
		if not Geometry2D.is_point_in_polygon(o, pc):
			o = _centroid(pc)
		out.append({"a": c["a"], "b": c["b"], "na": c["na"], "nb": c["nb"], "ea": run[0], "eb": run[run.size() - 1],
			"kerb": run, "o": o, "cut": true, "straight": bool(c.get("straight", false))})
	# in order round the centre, from the corner's own start
	out.sort_custom(func(p, q): return fposmod(((p["ea"] as Vector2) - C).angle() - a0 + 0.2, TAU) < fposmod(((q["ea"] as Vector2) - C).angle() - a0 + 0.2, TAU))
	return out

## The tarmac outline, going round: each corner's kerb line, then the circle across the next mouth.
static func outline(b: Dictionary, cs: Array) -> PackedVector2Array:
	var C := centre(b)
	var R := float(b["r"])
	var out := PackedVector2Array()
	var n := cs.size()
	for k in n:
		var kerb: PackedVector2Array = cs[k]["kerb"]
		out.append_array(kerb)
		var nk: PackedVector2Array = cs[(k + 1) % n]["kerb"]
		var a0 := (kerb[kerb.size() - 1] - C).angle()
		var a1 := (nk[0] - C).angle()
		var da := fposmod(a1 - a0, TAU)          # across the mouth, going round the same way as the kerbs
		if n > 1 and da > PI * 1.5:
			continue                             # the next kerb starts where this one ends (or just short of it)
		var m := int(da * R / ARC_STEP)
		for j in range(1, m):
			var a := a0 + da * float(j) / float(m)
			out.append(C + Vector2(cos(a), sin(a)) * R)
	return out

## Everything drawn from a box, worked out once per world: {roads (roads() with `t` moved out to where
## each road's kerbs really are straight again), corners (cut back to the ridden strips), outline (the
## tarmac's edge), star (true if every point of the outline can be seen from the centre), strips}.
static func _layout_old(world: WorldData, b: Dictionary) -> Dictionary:
	var key := "jbox_layout_%d" % int(round(float(b.get("s", 0.0)) * 10.0))
	var C := centre(b)
	var R := float(b["r"])
	var rd := roads(b, world)
	var u_in := Vector2.ZERO
	var u_out := Vector2.ZERO
	for r in rd:
		if int(r["route"]) < 0:
			u_in = r["u"]
		elif int(r["route"]) > 0:
			u_out = r["u"]
	var strips := ride_strips(world, b, ride_side(world), u_in.dot(u_out) < -0.97)
	# ... and each side road's own tarmac where it crosses the circle. A side road starts at the route,
	# not at the box's centre, so it meets the circle a little askew of the straight road the box draws
	# for it: up to half a metre of the corner's kerb and pavement lay on the side road's edge there.
	for r0 in b["roads"]:
		if int(r0["arm"]) >= 0:
			var band := _arm_strip(world, int(r0["arm"]), C, R)
			if band.size() >= 4:
				strips.append(band)
	if OS.get_environment("VELOSCAPE_NO_BOX_TRIM") == "1":
		strips = []          # testing: the boxes as the builder laid them out (pave_check.gd's RIDE_CHECK then shows why)
	var cs: Array = []
	for c in corners(b, rd):
		cs.append_array(_trim(C, R, c, strips))
	# Each road's kerbs are straight from where the last point off its own kerb line is (worked out
	# here from the kerbs as drawn: the builder's `t` went with its own idea of the roads' directions).
	for k in rd.size():
		var r: Dictionary = rd[k]
		var u: Vector2 = r["u"]
		var nrm := Vector2(-u.y, u.x)
		var t := float(r["hw"]) + 1.0
		for c in cs:
			if int(c["a"]) != k and int(c["b"]) != k:
				continue
			var kerb: PackedVector2Array = c["kerb"]
			var other: Vector2 = rd[int(c["b"]) if int(c["a"]) == k else int(c["a"])]["u"]
			for p in kerb:
				var rel := p - C
				var along := rel.dot(u)
				# only the part of the kerb on this road's side of the corner
				if along <= 0.0 or along < rel.dot(other):
					continue
				if absf(absf(rel.dot(nrm)) - float(r["hw"])) > 0.12:
					t = maxf(t, along + 0.6)
		r["t"] = minf(t, R - 0.8)
	var ring := outline(b, cs) if not cs.is_empty() else PackedVector2Array()
	var star := ring.size() >= 3
	for k in ring.size():
		var p := ring[k] - C
		var q := ring[(k + 1) % ring.size()] - C
		if p.x * q.y - p.y * q.x < -1e-4:
			star = false
			break
	var out := {"roads": rd, "corners": cs, "outline": ring, "star": star, "strips": strips}
	if OS.get_environment("VELOSCAPE_BOX_DEBUG") == "1":
		var txt := "BOX s=%.1f r=%.1f star=%s:" % [float(b.get("s", 0.0)), R, str(star)]
		for r in rd:
			txt += " [%s %.1f deg hw %.1f t %.1f]" % ["in" if int(r["route"]) < 0 else ("out" if int(r["route"]) > 0 else "arm %d" % int(r["arm"])),
				rad_to_deg((r["u"] as Vector2).angle()), float(r["hw"]), float(r["t"])]
		txt += " | file:"
		for r in b["roads"]:
			txt += " %.1f" % rad_to_deg(Vector2(float(r["dx"]), float(r["dz"])).angle())
		txt += " | corners:"
		for c in cs:
			txt += " %d-%d(%d pts%s%s)" % [int(c["a"]), int(c["b"]), (c["kerb"] as PackedVector2Array).size(),
				" cut" if bool(c.get("cut", false)) else "", " straight" if bool(c.get("straight", false)) else ""]
		print(txt)
	world.set_meta(key, out)
	return out

## Road height at p: the level of the nearest point of the route within 70 m of the box's route
## distance (the box is laid on the route's own levels, so it meets the ribbon at the circle). Between
## two samples the level is interpolated, as the ribbon's is (it used to be the nearest sample's, a
## step of up to a sample's rise where the box met a sloping road).
static func _height_old(world: WorldData, b: Dictionary, p: Vector2) -> float:
	var R := world.route
	var S := WorldData.ROUTE_STRIDE
	var i0 := int(float(b["s"]) / world.spacing)
	var lo := maxi(0, i0 - 35)
	var hi := mini(world.route_n, i0 + 36)
	var best := 1e18
	var bi := -1
	for i in range(lo, hi):
		var dx: float = R[i * S] - p.x
		var dz: float = R[i * S + 2] - p.y
		var d := dx * dx + dz * dz
		if d < best:
			best = d
			bi = i
	if bi < 0:
		return float(b["y"])
	var y: float = R[bi * S + 1]
	for j in [bi - 1, bi]:
		if j < lo or j + 1 >= hi:
			continue
		var a := Vector2(R[j * S], R[j * S + 2])
		var ab := Vector2(R[(j + 1) * S], R[(j + 1) * S + 2]) - a
		var l2 := ab.length_squared()
		if l2 < 1e-6:
			continue
		var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
		var d := (a + ab * t).distance_squared_to(p)
		if d <= best + 1e-6:
			best = d
			y = lerpf(R[j * S + 1], R[(j + 1) * S + 1], t)
	return y

# ------------------------------------------------------------------------------------------------
## MERGED LAYOUT (5 Dec 2026, owner: "the road lay outs are still wild and go really messed up at
## junctions, find a work around or use a different map model"). What was wrong with the layout above:
## it drew every road as a straight carriageway out of the box's centre and then cut its corner blocks
## back to wherever the real roads ran (ride strips, side roads' mouths), so a box whose roads were not
## dead straight through its centre came out as zig-zag kerbs, pavement islands, diagonal fans and
## wedges of tarmac (Demo Loop km 1.60 / 2.60 / 4.62, New file 1 km 0.96 / 3.13 / 10.62, Sample Peak
## Loop km 1.88 / 2.54). Now the tarmac IS the real roads: the route's own ribbon (every pass) and each
## side road's own tarmac (its mesh's edge columns) are merged into one shape, the corners where they
## meet are rounded to the box's kerb radius (a morphological closing: grow by the radius, merge, shrink
## back: only the inside corners change), and it is cut to the circle. Where the route TURNS in a box its
## straight legs are carried on to where they meet, so the outside of the turn is a square corner (the
## owner's crossroads diagram) while the inside follows the ridden curve. The kerbs are the outline's
## runs inside the circle. Each road's centre line is where it really crosses the circle (`q`, `u` its
## direction there, `o` its sideways offset from the centre), so stop / give-way lines sit on the road.
## VELOSCAPE_OLD_BOX=1 brings back the old layout for comparison.
const PAD := 6.0             # m beyond the circle the real road shapes are taken (cut back to the circle)
const KERB_MIN := 2.0        # m: kerb radius where roads meet (the builder's BOX_KERB_R / SIDE_KERB_R)
const CLOSE_SCALE := 12.0     # _close works this much larger (finer kerb curves)
const LEG_DEG := 25.0        # the route turning more than this in a box: straight legs, square outer corner
const EDGE_EPS := 0.05       # m inside the circle a point of the outline is a kerb
const MIN_KERB := 0.8        # m: shorter kerb runs are only outline (no verge, no pavement)

static func layout(world: WorldData, b: Dictionary) -> Dictionary:
	var key := "jbox_layout_%d" % int(round(float(b.get("s", 0.0)) * 10.0))
	if world.has_meta(key):
		return world.get_meta(key)
	if OS.get_environment("VELOSCAPE_OLD_BOX") == "1":
		return _layout_old(world, b)
	var C := centre(b)
	var R := float(b["r"])
	var lim := R + PAD
	var ib := int(round(float(b.get("s", 0.0)) / world.spacing))
	var shapes: Array = []
	var passes: Array = _passes(world, C, R, lim)
	var main_k := -1
	for k in passes.size():
		var ps: Dictionary = passes[k]
		shapes.append(_ribbon_poly(world, int(ps["i0"]), int(ps["i1"])))
		if main_k < 0 and ib >= int(ps["i0"]) - 2 and ib <= int(ps["i1"]) + 2:
			main_k = k
		# the route turning in the box: its straight legs carried on to where they meet
		if ps["in"] != null and ps["out"] != null:
			var fi: Vector2 = ps["in"]["f"]
			var fo: Vector2 = ps["out"]["f"]
			if fi.dot(fo) < cos(deg_to_rad(LEG_DEG)):
				var A = _intersect(ps["in"]["q"], fi, ps["out"]["q"], fo)
				if A != null and (A as Vector2).distance_to(C) < R:
					var hwi := float(ps["in"]["hw"])
					var hwo := float(ps["out"]["hw"])
					var qi: Vector2 = ps["in"]["q"]
					var qo: Vector2 = ps["out"]["q"]
					shapes.append_array(_legs(A as Vector2, fi, fo, qi, qo, hwi, hwo))
	if main_k < 0 and not passes.is_empty():
		var bd := 1 << 30
		for k in passes.size():
			var dk := absi((int(passes[k]["i0"]) + int(passes[k]["i1"])) / 2 - ib)
			if dk < bd:
				bd = dk
				main_k = k
	var crossings := {}      # arm index -> {q, f, hw}
	var arm_ps := {}         # arm index -> _arm_poly
	for ai in world.junction_arms.size():
		var ap: Dictionary = _arm_poly(world, ai, C, R, lim)
		if ap.is_empty():
			continue
		arm_ps[ai] = ap
		if ap.has("cross"):
			crossings[ai] = ap["cross"]
	var rd := _roads_new(world, b, passes[main_k] if main_k >= 0 else {}, crossings)
	# A box whose main road is not the route's way through (9 Dec 2026): that road's own smooth carriageway (main_band's)
	# is part of the tarmac, so its kerbs run on across the box (where the pieces met short of it the far kerb had a
	# 0.8 m dent: Demo Loop km 14.02). Only for a main road bending under 45 degrees in the box. A side road that is
	# half of that main road brings only its tarmac from the circle out: inside, the band is that road. Signal boxes
	# too: at New file 1 km 0.96 the main road through the lights jogs 2.5 m sideways and its side-road half, carried
	# straight back to the route's line, bulged 2 m into the road. Not where the main road IS the route's way through
	# (the ribbon is that road).
	var band_arms := {}
	var core := _band_core(rd)
	if not core.is_empty() and (rd[int(core["a"])]["u"] as Vector2).dot(rd[int(core["b"])]["u"]) < -0.7 			and (int(rd[int(core["a"])]["route"]) == 0 or int(rd[int(core["b"])]["route"]) == 0):
		shapes.append(_band_poly(core, rd))
		for ri in [int(core["a"]), int(core["b"])]:
			if int(rd[ri]["route"]) == 0:
				band_arms[int(rd[ri]["arm"])] = true
	for ai in arm_ps:
		var ap: Dictionary = arm_ps[ai]
		if band_arms.has(ai) and ap.has("outer"):
			shapes.append(ap["outer"])
		else:
			shapes.append(ap.get("box", ap["poly"]))
	var kr := maxf(float(b.get("kerb", KERB_MIN)), KERB_MIN)
	var uni := _union(shapes)
	var merged := _close(uni, kr, C)
	if OS.get_environment("VELOSCAPE_BOX_DEBUG") == "2":
		var st2 := "BOXSHAPES s=%.1f arms %s shapes:" % [float(b.get("s", 0.0)), str(crossings.keys())]
		for sh in shapes:
			st2 += " %d pts %.1f m2 cw=%s;" % [(sh as PackedVector2Array).size(), _area(sh), str(Geometry2D.is_polygon_clockwise(sh))]
		st2 += " | union:"
		for sh in uni:
			st2 += " %d pts %.1f m2;" % [(sh as PackedVector2Array).size(), _area(sh)]
		st2 += " | closed:"
		for sh in merged:
			st2 += " %d pts %.1f m2;" % [(sh as PackedVector2Array).size(), _area(sh)]
		print(st2)
	var circ := PackedVector2Array()
	var nc := clampi(int(TAU * R / 0.4), 48, 400)
	for k in nc:
		var a := TAU * float(k) / float(nc)
		circ.append(C + Vector2(cos(a), sin(a)) * R)
	var pieces: Array = []
	for m in merged:
		for q in Geometry2D.intersect_polygons(m, circ):
			if Geometry2D.is_polygon_clockwise(q) or absf(_area(q)) < 0.5:
				continue
			var cq := _clean(q)
			if cq.size() >= 3:
				pieces.append(cq)
	var main_piece := PackedVector2Array()
	var best_a := -1.0
	for pc in pieces:
		var ar := absf(_area(pc))
		if Geometry2D.is_point_in_polygon(C, pc):
			ar += 1e6
		if ar > best_a:
			best_a = ar
			main_piece = pc
	var cs: Array = []
	for pc in pieces:
		for run in _kerb_runs(C, R, pc):
			var c := _corner(C, run, rd)
			if not c.is_empty():
				cs.append(c)
	_road_t(C, R, rd, cs)
	var star := false
	var out := {"roads": rd, "corners": cs, "outline": main_piece, "pieces": pieces, "star": star, "strips": [],
		"merged": true}
	if main_k >= 0:
		var mp: Dictionary = passes[main_k]
		if mp["in"] != null:
			out["s_in"] = float(mp["in"]["s"])
		if mp["out"] != null:
			out["s_out"] = float(mp["out"]["s"])
	if OS.get_environment("VELOSCAPE_BOX_DUMP") != "":
		_dump_box(OS.get_environment("VELOSCAPE_BOX_DUMP"), b, {"shapes": shapes, "union": uni, "merged": merged,
			"pieces": pieces, "corners": cs, "roads": rd})
	if OS.get_environment("VELOSCAPE_BOX_DEBUG") == "1":
		var txt := "BOX s=%.1f r=%.1f pieces=%d corners=%d:" % [float(b.get("s", 0.0)), R, pieces.size(), cs.size()]
		for r in rd:
			txt += " [%s %.1f deg hw %.1f t %.1f o %.2f]" % ["in" if int(r["route"]) < 0 else ("out" if int(r["route"]) > 0 else "arm %d" % int(r["arm"])),
				rad_to_deg((r["u"] as Vector2).angle()), float(r["hw"]), float(r["t"]), (r["o"] as Vector2).length()]
		for c in cs:
			var lg := legs(c["kerb"])
			txt += " %d-%d(%d pts %.1f m legs %.1f/%.1f%s)" % [int(c["a"]), int(c["b"]), (c["kerb"] as PackedVector2Array).size(), float(c["length"]), lg.x, lg.y, " straight" if bool(c["straight"]) else ""]
		print(txt)
	world.set_meta(key, out)
	return out

## The main road through a junction box whose main road is not the route's own way through it (owner, 9 Dec 2026:
## "really look at the road markings and layouts, still the most glitchy thing in game"). street_xings.gd used to
## paint such a box with a straight chord between the two main roads for the centre line, a dashed edge line the
## whole width of the circle (out over the grass where the main road bent) and give-way lines `t` metres up each
## other road, square to that road: set back 3-10 m from the main road and slanted. Now the main road has its own
## smooth centre line from where one of its two roads crosses the circle to where the other does (cubic Hermite,
## leaving and arriving along each road's own direction), its half width eased between the two, and every other
## road the point where its centre line meets the main road's edge: its give-way line runs along that edge.
## {} without a main pair. {pts (every BAND_STEP m from road a to road b), arc, hw, nrm ((-t.y, t.x) of the
## tangent), length, a, b (indices into layout's roads), minor: [{ri, x (on the edge), side (+1 = the nrm side),
## lam (how far in from where that road crosses the circle)}]}
const BAND_STEP := 0.25
static func main_band(world: WorldData, b: Dictionary) -> Dictionary:
	var key := "jbox_band_%d" % int(round(float(b.get("s", 0.0)) * 10.0))
	if world.has_meta(key):
		return world.get_meta(key)
	var out := {}
	var lay := layout(world, b)
	var rd: Array = lay["roads"]
	var core := _band_core(rd)
	if not core.is_empty():
		var maj := [int(core["a"]), int(core["b"])]
		var pts: PackedVector2Array = core["pts"]
		var arc: PackedFloat32Array = core["arc"]
		var hws: PackedFloat32Array = core["hw"]
		var nrm: PackedVector2Array = core["nrm"]
		var total := float(core["length"])
		var n := pts.size()
		if true:
			var minor: Array = []
			for ri in rd.size():
				if ri == int(maj[0]) or ri == int(maj[1]):
					continue
				var q: Vector2 = rd[ri]["q"]
				var u: Vector2 = rd[ri]["u"]
				var kn := _nearest_k(pts, q)
				var sd := 1.0 if (q - pts[kn]).dot(nrm[kn]) >= 0.0 else -1.0
				var far := q - u * (2.0 * float(b["r"]) + 6.0)
				var X = null
				var best := 1e18
				for k in n - 1:
					var e0 := pts[k] + nrm[k] * (sd * hws[k])
					var e1 := pts[k + 1] + nrm[k + 1] * (sd * hws[k + 1])
					var hit = Geometry2D.segment_intersects_segment(q, far, e0, e1)
					if hit != null and q.distance_to(hit) < best:
						best = q.distance_to(hit)
						X = hit
				if X == null:
					var kc := _nearest_k(pts, q - u * q.distance_to(pts[kn]))
					X = pts[kc] + nrm[kc] * (sd * hws[kc])
				# The band is a smooth guess at the main road; its edge can sit up to a metre off the real kerbs. The
				# give-way line follows the real kerbs either side of the mouth instead (9 Dec 2026: at Demo Loop km
				# 13.67 it ran on 4 m along the main road's own kerb).
				var off := _mouth_offsets(pts, nrm, hws, sd, X, centre(b), float(b["r"]), lay["pieces"], float(rd[ri]["hw"]))
				var best2 := 1e18
				for k in n - 1:
					var e0 := pts[k] + nrm[k] * (sd * (hws[k] + off[k]))
					var e1 := pts[k + 1] + nrm[k + 1] * (sd * (hws[k + 1] + off[k + 1]))
					var hit = Geometry2D.segment_intersects_segment(q, far, e0, e1)
					if hit != null and q.distance_to(hit) < best2:
						best2 = q.distance_to(hit)
						X = hit
				minor.append({"ri": ri, "x": X, "side": sd, "lam": q.distance_to(X), "off": off})
			out = {"pts": pts, "arc": arc, "hw": hws, "nrm": nrm, "length": total, "a": int(maj[0]), "b": int(maj[1]),
				"minor": minor}
			if OS.get_environment("VELOSCAPE_BOX_DUMP") != "":
				_dump_box(OS.get_environment("VELOSCAPE_BOX_DUMP"), b, {"band": out}, "band")
	world.set_meta(key, out)
	return out

## Test aid: VELOSCAPE_BOX_DUMP=<folder> writes each box's shapes (and band) as JSON for a plot.
static func _dump_box(folder: String, b: Dictionary, what: Dictionary, tag: String = "layout") -> void:
	var data := {"s": float(b.get("s", 0.0)), "x": float(b["x"]), "z": float(b["z"]), "r": float(b["r"]),
		"signals": bool(b.get("signals", false))}
	data.merge(_dump_conv(what))
	DirAccess.make_dir_recursive_absolute(folder)
	var f := FileAccess.open(folder.path_join("box_%s_%d.json" % [tag, int(round(float(b.get("s", 0.0))))]), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data))

static func _dump_conv(v: Variant) -> Variant:
	if v is PackedVector2Array:
		var a: Array = []
		for p in v:
			a.append([snappedf(p.x, 0.001), snappedf(p.y, 0.001)])
		return a
	if v is Vector2:
		return [snappedf(v.x, 0.001), snappedf(v.y, 0.001)]
	if v is PackedFloat32Array:
		return Array(v)
	if v is Array:
		var a2: Array = []
		for x in v:
			a2.append(_dump_conv(x))
		return a2
	if v is Dictionary:
		var d := {}
		for k in v:
			d[str(k)] = _dump_conv(v[k])
		return d
	return v

## Is p on the box's tarmac (inside the merged shape, within the circle)?
static func _on_tar(p: Vector2, C: Vector2, R: float, pieces: Array) -> bool:
	if p.distance_to(C) > R - 0.05:
		return false
	for pc in pieces:
		if Geometry2D.is_point_in_polygon(p, pc):
			return true
	return false

## How far the tarmac reaches from p0 along nn: the kerb's distance; -1 = open (on to the circle: a mouth), -2 = p0
## itself is off the tarmac.
static func _kerb_d(p0: Vector2, nn: Vector2, hk: float, C: Vector2, R: float, pieces: Array) -> float:
	if not _on_tar(p0, C, R, pieces):
		return -2.0
	var d := 0.3
	while d < hk + 7.0:
		if not _on_tar(p0 + nn * d, C, R, pieces):
			break
		d += 0.2
	if d >= hk + 7.0:
		return -1.0
	var lo := d - 0.2
	var hi := d
	for it in 6:
		var mid := (lo + hi) * 0.5
		if _on_tar(p0 + nn * mid, C, R, pieces):
			lo = mid
		else:
			hi = mid
	if (p0 + nn * hi).distance_to(C) > R - 0.3:
		return -1.0
	return lo

## Per band point, how far the main road's edge on side sd really lies beyond the band's edge, for the mouth of the
## road crossing it at X: the real kerb a few metres either side of the mouth (the low quarter of what is measured
## there, past the corner's curve), straight across the mouth from one to the other. 0 where nothing was found.
static func _mouth_offsets(pts: PackedVector2Array, nrm: PackedVector2Array, hws: PackedFloat32Array, sd: float,
		X: Vector2, C: Vector2, R: float, pieces: Array, hwm: float) -> PackedFloat32Array:
	var n := pts.size()
	var off := PackedFloat32Array()
	off.resize(n)
	var kx := 0
	var bd := 1e18
	for k in n:
		var dd := (pts[k] + nrm[k] * (sd * hws[k])).distance_squared_to(X)
		if dd < bd:
			bd = dd
			kx = k
	var w := int(ceil((hwm + 9.0) / BAND_STEP))
	var k0 := maxi(0, kx - w)
	var k1 := mini(n - 1, kx + w)
	var dk := {}
	for k in range(k0, k1 + 1):
		dk[k] = _kerb_d(pts[k], nrm[k] * sd, hws[k], C, R, pieces)
	var is_mouth := func(k: int) -> bool:
		var v: float = dk[k]
		return v == -1.0 or v > hws[k] + 1.0
	if not is_mouth.call(kx):
		var found := false
		for step in range(1, int(hwm / BAND_STEP) + 1):
			for kk in [kx - step, kx + step]:
				if kk >= k0 and kk <= k1 and is_mouth.call(kk):
					kx = kk
					found = true
					break
			if found:
				break
		if not found:
			return off
	var ends := []          # [corner end index, offset beyond it] for the low side, then the high side
	for dirn: int in [-1, 1]:
		var k := kx
		while k + dirn >= k0 and k + dirn <= k1 and is_mouth.call(k + dirn):
			k += dirn
		var ke := k + dirn
		var vals: Array = []
		var kk := ke
		while kk >= k0 and kk <= k1 and absi(kk - ke) <= int(4.0 / BAND_STEP):
			var v: float = dk[kk]
			if v >= 0.0 and absf(v - hws[kk]) <= 1.6:
				vals.append(v - hws[kk])
			kk += dirn
		if vals.size() >= 3:
			vals.sort()
			ends.append([clampi(ke, 0, n - 1), float(vals[int(vals.size() * 0.25)])])
		else:
			ends.append([clampi(ke, 0, n - 1), INF])
	var ka: int = ends[0][0]
	var kb: int = ends[1][0]
	var oa: float = ends[0][1]
	var ob: float = ends[1][1]
	if is_inf(oa) and is_inf(ob):
		return off
	if is_inf(oa):
		oa = ob
	if is_inf(ob):
		ob = oa
	for k in n:
		if k <= ka:
			off[k] = oa
		elif k >= kb:
			off[k] = ob
		else:
			off[k] = lerpf(oa, ob, float(k - ka) / float(maxi(kb - ka, 1)))
	return off

## The main road's smooth line across a box (see main_band), without the other roads: {} without a main pair.
static func _band_core(rd: Array) -> Dictionary:
	var maj := major_pair(rd)
	if maj.size() != 2:
		return {}
	var ra: Dictionary = rd[int(maj[0])]
	var rb: Dictionary = rd[int(maj[1])]
	var A: Vector2 = ra["q"]
	var B: Vector2 = rb["q"]
	var ch := A.distance_to(B)
	if ch <= 2.0:
		return {}
	var T0: Vector2 = -(ra["u"] as Vector2) * ch
	var T1: Vector2 = (rb["u"] as Vector2) * ch
	var raw := PackedVector2Array()
	var racc := PackedFloat32Array()
	for i in 241:
		var t := float(i) / 240.0
		var t2 := t * t
		var t3 := t2 * t
		var p := A * (2.0 * t3 - 3.0 * t2 + 1.0) + T0 * (t3 - 2.0 * t2 + t) + B * (3.0 * t2 - 2.0 * t3) + T1 * (t3 - t2)
		racc.append(0.0 if i == 0 else racc[i - 1] + p.distance_to(raw[i - 1]))
		raw.append(p)
	var total := racc[racc.size() - 1]
	var n := maxi(2, int(ceil(total / BAND_STEP)) + 1)
	var pts := PackedVector2Array()
	var arc := PackedFloat32Array()
	var hws := PackedFloat32Array()
	var hwa := float(ra["hw"])
	var hwb := float(rb["hw"])
	var j := 0
	for k in n:
		var d := total * float(k) / float(n - 1)
		while j < raw.size() - 2 and racc[j + 1] < d:
			j += 1
		var f := clampf((d - racc[j]) / maxf(racc[j + 1] - racc[j], 1e-6), 0.0, 1.0)
		pts.append(raw[j].lerp(raw[j + 1], f))
		arc.append(d)
		hws.append(lerpf(hwa, hwb, smoothstep(0.0, 1.0, d / total)))
	var nrm := PackedVector2Array()
	for k in n:
		var tg := (pts[mini(k + 1, n - 1)] - pts[maxi(k - 1, 0)]).normalized()
		nrm.append(Vector2(-tg.y, tg.x))
	return {"pts": pts, "arc": arc, "hw": hws, "nrm": nrm, "length": total, "a": int(maj[0]), "b": int(maj[1])}

## The band as a tarmac polygon, carried 1 m on past the circle at both ends along its roads.
static func _band_poly(core: Dictionary, rd: Array) -> PackedVector2Array:
	var pts: PackedVector2Array = core["pts"]
	var hws: PackedFloat32Array = core["hw"]
	var nrm: PackedVector2Array = core["nrm"]
	var n := pts.size()
	var ua: Vector2 = rd[int(core["a"])]["u"]
	var ub: Vector2 = rd[int(core["b"])]["u"]
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	left.append(pts[0] + ua * 1.0 + nrm[0] * hws[0])
	right.append(pts[0] + ua * 1.0 - nrm[0] * hws[0])
	for k in n:
		left.append(pts[k] + nrm[k] * hws[k])
		right.append(pts[k] - nrm[k] * hws[k])
	left.append(pts[n - 1] + ub * 1.0 + nrm[n - 1] * hws[n - 1])
	right.append(pts[n - 1] + ub * 1.0 - nrm[n - 1] * hws[n - 1])
	right.reverse()
	left.append_array(right)
	return left

## The straight legs of a route turning in a box, carried on to where they meet: each ends on the OTHER road's
## outer edge line, so the two share the square outside corner exactly (square ends `hw` past the meeting point
## poked a corner up to 1.2 m out of the other road's kerb wherever the roads did not meet at a right angle: Demo
## Loop km 13.67 / 14.02, 9 Dec 2026). Roads meeting too sharply for that keep the square-ended legs.
static func _legs(A: Vector2, fi: Vector2, fo: Vector2, qi: Vector2, qo: Vector2, hwi: float, hwo: float) -> Array:
	var sg := -1.0 if fi.cross(fo) > 0.0 else 1.0      # the outside of the turn (x east, z south: cross < 0 = left)
	var ni := Vector2(-fi.y, fi.x) * sg
	var no := Vector2(-fo.y, fo.x) * sg
	var O = _intersect(A + ni * hwi, fi, A + no * hwo, fo)
	var Li = _intersect(A - ni * hwi, fi, A + no * hwo, fo)
	var Lo = _intersect(A + ni * hwi, fi, A - no * hwo, fo)
	var bi := A - fi * (qi.distance_to(A) + PAD)
	var bo := A + fo * (qo.distance_to(A) + PAD)
	var ok := O != null and Li != null and Lo != null
	if ok:
		var lim := hwi + hwo + 3.0
		ok = (O as Vector2).distance_to(A) < lim and (Li as Vector2).distance_to(A) < lim and (Lo as Vector2).distance_to(A) < lim
	var leg_in := PackedVector2Array()
	var leg_out := PackedVector2Array()
	if ok:
		leg_in = PackedVector2Array([bi + ni * hwi, O, Li, bi - ni * hwi])
		leg_out = PackedVector2Array([O, bo + no * hwo, bo - no * hwo, Lo])
		ok = _convex(leg_in) and _convex(leg_out)
	if not ok:
		return [_rect(A, fi, -(qi.distance_to(A) + PAD), hwo, hwi), _rect(A, fo, -hwi, qo.distance_to(A) + PAD, hwo)]
	return [leg_in, leg_out]

static func _convex(p: PackedVector2Array) -> bool:
	var n := p.size()
	var sgn := 0.0
	for k in n:
		var c := (p[(k + 1) % n] - p[k]).cross(p[(k + 2) % n] - p[(k + 1) % n])
		if absf(c) < 1e-6:
			continue
		if sgn == 0.0:
			sgn = signf(c)
		elif signf(c) != sgn:
			return false
	return sgn != 0.0

static func _nearest_k(pts: PackedVector2Array, p: Vector2) -> int:
	var bk := 0
	var bd := 1e18
	for k in pts.size():
		var d := pts[k].distance_squared_to(p)
		if d < bd:
			bd = d
			bk = k
	return bk

## The route's ribbon frame at sample j, as road.gd _chunk draws it: [centre, forward (over +-2 samples), half width, s].
static func _frame(world: WorldData, j: int) -> Array:
	var Rt := world.route
	var S := WorldData.ROUTE_STRIDE
	var ip := world._ridx(j - 2)
	var inx := world._ridx(j + 2)
	var fwd := Vector2(Rt[inx * S] - Rt[ip * S], Rt[inx * S + 2] - Rt[ip * S + 2]).normalized()
	return [Vector2(Rt[j * S], Rt[j * S + 2]), fwd, float(Rt[j * S + 4]), float(Rt[j * S + 7])]

## Every pass of the route within `lim` of C: [{i0, i1 (last sample), in / out: {q, f (forward), hw, s} where
## it crosses the circle R going in / out, or null}].
static func _passes(world: WorldData, C: Vector2, R: float, lim: float) -> Array:
	var Rt := world.route
	var S := WorldData.ROUTE_STRIDE
	var out: Array = []
	var start := -1
	for i in world.route_n + 1:
		var inside := false
		if i < world.route_n:
			inside = Vector2(Rt[i * S] - C.x, Rt[i * S + 2] - C.y).length() < lim
		if inside and start < 0:
			start = i
		elif not inside and start >= 0:
			if i - start >= 2:
				var ps := {"i0": start, "i1": i - 1, "in": null, "out": null}
				for j in range(start + 1, i):
					var fa: Array = _frame(world, j - 1)
					var fb: Array = _frame(world, j)
					var da := (fa[0] as Vector2).distance_to(C)
					var db := (fb[0] as Vector2).distance_to(C)
					if (da >= R) == (db >= R):
						continue
					var f := clampf((da - R) / (da - db), 0.0, 1.0)
					var x := {"q": (fa[0] as Vector2).lerp(fb[0], f), "f": (fa[1] as Vector2).lerp(fb[1], f).normalized(),
						"hw": lerpf(fa[2], fb[2], f), "s": lerpf(fa[3], fb[3], f)}
					if da >= R:
						if ps["in"] == null:
							ps["in"] = x
					else:
						ps["out"] = x
				out.append(ps)
			start = -1
	return out

## The ribbon's tarmac from sample i0 to i1 as one polygon (left edge out, right edge back).
static func _ribbon_poly(world: WorldData, i0: int, i1: int) -> PackedVector2Array:
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	for j in range(i0, i1 + 1):
		var fr: Array = _frame(world, j)
		var c: Vector2 = fr[0]
		var f: Vector2 = fr[1]
		var n := Vector2(-f.y, f.x) * float(fr[2])
		left.append(c - n)
		right.append(c + n)
	right.reverse()
	left.append_array(right)
	return left

## A straight piece of road along f from A: `a0`..`a1` along it, `hw` either side.
static func _rect(A: Vector2, f: Vector2, a0: float, a1: float, hw: float) -> PackedVector2Array:
	var n := Vector2(-f.y, f.x) * hw
	return PackedVector2Array([A + f * a0 - n, A + f * a1 - n, A + f * a1 + n, A + f * a0 + n])

## Side road `ai`'s tarmac (the edge columns of its mesh) over the rows that come within `lim` of C:
## {poly, cross: {q, f, hw} where its centre line leaves the circle R}, or {} if it doesn't come near.
static func _arm_poly(world: WorldData, ai: int, C: Vector2, R: float, lim: float) -> Dictionary:
	var arm: Dictionary = world.junction_arms[ai]
	var cols := world.junction_cols
	var st := world.junction_stride
	var rows := int(arm["rows"])
	var o := int(arm["offset"])
	var V := world.junction_verts
	if rows < 2 or cols < 4 or (o + rows * cols) * st > V.size():
		return {}
	var r0 := -1
	var r1 := -1
	for r in rows:
		var near := false
		for c in [1, cols >> 1, cols - 2]:
			var q := (o + r * cols + int(c)) * st
			if Vector2(V[q] - C.x, V[q + 2] - C.y).length() < lim:
				near = true
				break
		if near:
			if r0 < 0:
				r0 = r
			r1 = r
		elif r0 >= 0:
			break
	if r0 < 0 or r1 - r0 < 1:
		return {}
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	var mid := PackedVector2Array()
	var any_in := false
	var hw := float(arm.get("hw", 3.0))
	var rs := -1        # the first row past the mouth's flare: the road's own width again
	for r in range(r0, r1 + 1):
		var ql := (o + r * cols + 1) * st
		var qr := (o + r * cols + cols - 2) * st
		var qm := (o + r * cols + (cols >> 1)) * st
		var pl := Vector2(V[ql], V[ql + 2])
		var pr := Vector2(V[qr], V[qr + 2])
		var pm := Vector2(V[qm], V[qm + 2])
		left.append(pl)
		right.append(pr)
		mid.append(pm)
		if pl.distance_to(C) < R or pr.distance_to(C) < R:
			any_in = true
		if rs < 0 and pl.distance_to(pr) <= 2.0 * hw + maxf(0.15, 0.06 * hw):
			rs = r
	if not any_in:
		return {}
	var out := {"poly": _rows_poly(left, right, 0, PackedVector2Array())}
	# The mouth carried straight back (9 Dec 2026): the builder shaped each side road's flare and kerb fillets against
	# ITS route edge, not the box's tarmac (the legs of a turn, eased widths), and their tips poked up to 0.8 m out of
	# the box's kerbs (Demo Loop km 13.67 / 14.02; the signal boxes at km 1.45 / 3.40 / 4.62). The road's straight part
	# runs on to its junction point on the route's centre line (`w` of the first straight row) and the box's closing
	# rounds that corner like every other.
	if rs >= 0:
		var k := rs - r0
		var across := right[k] - left[k]
		var dir := Vector2(-across.y, across.x).normalized()
		var ref := (mid[mid.size() - 1] - mid[k]) if k < mid.size() - 1 else (mid[k] - mid[0])
		if dir.dot(ref) < 0.0:
			dir = -dir
		var e := maxf(V[(o + rs * cols + (cols >> 1)) * st + 4], 0.0) + 0.5
		out["box"] = _rows_poly(left, right, k, PackedVector2Array([left[k] - dir * e, right[k] - dir * e]))
	for r in range(maxi(r0, 1), r1 + 1):
		var qa := (o + (r - 1) * cols + (cols >> 1)) * st
		var qb := (o + r * cols + (cols >> 1)) * st
		var pa := Vector2(V[qa], V[qa + 2])
		var pb := Vector2(V[qb], V[qb + 2])
		var da := pa.distance_to(C)
		var db := pb.distance_to(C)
		if da < R and db >= R:
			var f := clampf((R - da) / maxf(db - da, 1e-6), 0.0, 1.0)
			var q2 := (o + mini(r + 1, rows - 1) * cols + (cols >> 1)) * st
			var q0 := (o + maxi(r - 2, 0) * cols + (cols >> 1)) * st
			var dir := Vector2(V[q2] - V[q0], V[q2 + 2] - V[q0 + 2]).normalized()
			out["cross"] = {"q": pa.lerp(pb, f), "f": dir, "hw": hw}
			# a main road's side road (main_band) from the circle out, led by its edges right on the circle: inside,
			# the band is that road (rows inside poked up to 0.5 m past the band where the road bends, km 2.60)
			if r > r0:
				var k0 := r - 1 - r0
				out["outer"] = _rows_poly(left, right, k0 + 1, PackedVector2Array([left[k0].lerp(left[k0 + 1], f),
					right[k0].lerp(right[k0 + 1], f)]))
			break
	return out

## A road's outline from its edge rows `left` / `right` (from row k on), led by `lead` = [left, right] points before row k.
static func _rows_poly(left: PackedVector2Array, right: PackedVector2Array, k: int, lead: PackedVector2Array) -> PackedVector2Array:
	var pl := PackedVector2Array()
	var pr := PackedVector2Array()
	if lead.size() == 2:
		pl.append(lead[0])
		pr.append(lead[1])
	pl.append_array(left.slice(k))
	pr.append_array(right.slice(k))
	pr.reverse()
	pl.append_array(pr)
	return pl

## The box's roads in angle order round the centre (by where each crosses the circle): [{u (its direction
## out of the box where it crosses the circle), q (that point), o (the road's centre line is C + o + u x along),
## hw, t, route, arm, rank}]. The route's in / out roads come from its main pass through the box; side
## roads from their own tarmac; a road that doesn't cross the circle keeps the builder's straight line.
static func _roads_new(world: WorldData, b: Dictionary, mp: Dictionary, crossings: Dictionary) -> Array:
	var C := centre(b)
	var R := float(b["r"])
	var out: Array = []
	var lim := cos(deg_to_rad(DOUBLE_DEG))
	for own in [true, false]:
		for r in b["roads"]:
			var rt := int(r["route"])
			if (rt != 0) != own:
				continue
			var u := Vector2(float(r["dx"]), float(r["dz"])).normalized()
			var q := C + u * R
			var hw := float(r["hw"])
			var ai := int(r["arm"])
			if rt < 0 and not mp.is_empty() and mp["in"] != null:
				u = -(mp["in"]["f"] as Vector2)
				q = mp["in"]["q"]
				hw = float(mp["in"]["hw"])
			elif rt > 0 and not mp.is_empty() and mp["out"] != null:
				u = mp["out"]["f"]
				q = mp["out"]["q"]
				hw = float(mp["out"]["hw"])
			elif rt == 0 and crossings.has(ai):
				u = crossings[ai]["f"]
				q = crossings[ai]["q"]
				hw = float(crossings[ai]["hw"])
			var doubled := false
			for e in out:
				if u.dot(e["u"] as Vector2) > lim and (q - C).normalized().dot(((e["q"] as Vector2) - C).normalized()) > lim:
					doubled = true
					break
			if doubled:
				continue
			var rel := q - C
			var o := rel - u * rel.dot(u)
			out.append({"u": u, "q": q, "o": o, "hw": hw, "t": float(r["t"]), "route": rt, "arm": ai,
				"rank": float(r.get("rank", 4.0))})
	out.sort_custom(func(p, q): return ((p["q"] as Vector2) - C).angle() < ((q["q"] as Vector2) - C).angle())
	return out

## Union of polygons (any winding): the outer polygons left, holes filled. Every input is first turned to
## the outer winding: offset_polygon (_close) takes a clockwise polygon for a hole and SHRINKS it - a side
## road whose mesh runs the other way vanished from its box (New file 1 km 4.30 / 4.94: cut off by a kerb).
static func _union(polys: Array) -> Array:
	var acc: Array = []
	for p0 in polys:
		var p: PackedVector2Array = p0
		if p.size() < 3:
			continue
		if Geometry2D.is_polygon_clockwise(p):
			p = PackedVector2Array(p)
			p.reverse()
		var keep: Array = []
		for q0 in acc:
			var q: PackedVector2Array = q0
			var outers: Array = []
			for m in Geometry2D.merge_polygons(p, q):
				if not Geometry2D.is_polygon_clockwise(m):
					outers.append(m)
			if outers.size() == 1:
				p = outers[0]
			else:
				keep.append(q)
		keep.append(p)
		acc = keep
	return acc

## Morphological closing: grow by k (round joins), merge, shrink by k. Inside corners become arcs of
## radius k; outside corners and straight edges stay where they were. Done CLOSE_SCALE times larger about `at`:
## offset_polygon draws a round join to 0.25 units (Clipper2's arc tolerance as Godot sets it), so a 2 m kerb
## curve came out as two straight pieces with a 45-degree kink between them (9 Dec 2026).
static func _close(polys: Array, k: float, at: Vector2) -> Array:
	var grown: Array = []
	for p in polys:
		for g in Geometry2D.offset_polygon(_scaled(p, at, CLOSE_SCALE), k * CLOSE_SCALE, Geometry2D.JOIN_ROUND):
			if not Geometry2D.is_polygon_clockwise(g):
				grown.append(g)
	grown = _union(grown)
	var out: Array = []
	for g in grown:
		for s in Geometry2D.offset_polygon(g, -k * CLOSE_SCALE, Geometry2D.JOIN_ROUND):
			if not Geometry2D.is_polygon_clockwise(s):
				out.append(_scaled(s, Vector2.ZERO, 1.0 / CLOSE_SCALE, at))
	return out

## (p - at) x f + to
static func _scaled(p: PackedVector2Array, at: Vector2, f: float, to := Vector2.ZERO) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(p.size())
	for i in p.size():
		out[i] = (p[i] - at) * f + to
	return out

## Points closer than 6 cm to the one before dropped; points on a straight line between neighbours dropped.
static func _clean(p: PackedVector2Array) -> PackedVector2Array:
	var a := PackedVector2Array()
	for q in p:
		if a.is_empty() or a[a.size() - 1].distance_to(q) > 0.06:
			a.append(q)
	if a.size() > 3 and a[0].distance_to(a[a.size() - 1]) < 0.06:
		a.remove_at(a.size() - 1)
	var out := PackedVector2Array()
	var n := a.size()
	for k in n:
		var p0 := a[posmod(k - 1, n)]
		var p1 := a[k]
		var p2 := a[(k + 1) % n]
		var d0 := p1 - p0
		var d1 := p2 - p1
		if absf(d0.cross(d1)) < 0.0004 * d0.length() * d1.length() * 10.0 and d0.dot(d1) > 0.0 and (p2 - p0).length() < 3.0:
			continue
		out.append(p1)
	return out if out.size() >= 3 else a

## The kerbs of a piece of the box's tarmac: its outline's runs inside the circle, each with the point on
## the circle either side (the piece is walked with increasing angle round the centre). A piece wholly
## inside the circle is one closed kerb.
static func _kerb_runs(C: Vector2, R: float, pc0: PackedVector2Array) -> Array:
	var pc := pc0
	if Geometry2D.is_polygon_clockwise(pc):
		pc = PackedVector2Array(pc0)
		pc.reverse()
	var n := pc.size()
	var inner := PackedByteArray()
	inner.resize(n)
	var cnt := 0
	for k in n:
		inner[k] = 1 if pc[k].distance_to(C) < R - EDGE_EPS else 0
		cnt += inner[k]
	if cnt == 0:
		return []
	if cnt == n:
		var loop := PackedVector2Array(pc)
		loop.append(pc[0])
		return [loop]
	var runs: Array = []
	for k in n:
		if inner[k] == 1 and inner[posmod(k - 1, n)] == 0:
			var run := PackedVector2Array([pc[posmod(k - 1, n)]])
			var m := k
			while inner[m % n] == 1:
				run.append(pc[m % n])
				m += 1
			run.append(pc[m % n])
			runs.append(run)
	return runs

## A kerb run as a corner: {a, b (indices in roads: the road before it and after it going round), kerb,
## out (outward normal at each point, away from the tarmac), ea, eb, o (a point on the far side of the
## kerb), straight (one straight line)}; {} if it is too short to matter.
static func _corner(C: Vector2, run: PackedVector2Array, rd: Array) -> Dictionary:
	var n := run.size()
	var length := 0.0
	for k in n - 1:
		length += run[k].distance_to(run[k + 1])
	if length < MIN_KERB or rd.is_empty():
		return {}
	var outs := PackedVector2Array()
	for k in n:
		var d := (run[mini(k + 1, n - 1)] - run[maxi(k - 1, 0)]).normalized()
		outs.append(Vector2(d.y, -d.x))
	var a := 0
	var bb := 0
	var best_a := 1e9
	var best_b := 1e9
	var ang0 := (run[0] - C).angle()
	var ang1 := (run[n - 1] - C).angle()
	for k in rd.size():
		var aq := ((rd[k]["q"] as Vector2) - C).angle()
		var da := fposmod(ang0 - aq, TAU)
		var db := fposmod(aq - ang1, TAU)
		if da < best_a:
			best_a = da
			a = k
		if db < best_b:
			best_b = db
			bb = k
	# the middle of the kerb by length
	var half := length * 0.5
	var acc := 0.0
	var mid := run[0]
	var mid_n := outs[0]
	for k in n - 1:
		var l := run[k].distance_to(run[k + 1])
		if acc + l >= half:
			var f := (half - acc) / maxf(l, 1e-6)
			mid = run[k].lerp(run[k + 1], f)
			mid_n = outs[k].lerp(outs[k + 1], f).normalized()
			break
		acc += l
	var chord := run[n - 1] - run[0]
	var straight := chord.length() > 4.0
	if straight:
		var cn := Vector2(-chord.y, chord.x).normalized()
		for p in run:
			if absf((p - run[0]).dot(cn)) > 0.3:
				straight = false
				break
	return {"a": a, "b": bb, "kerb": run, "out": outs, "ea": run[0], "eb": run[n - 1], "o": mid + mid_n * 2.5,
		"straight": straight, "length": length}

## Each road's `t`: where its kerbs are straight again going out (the last kerb point next to it that is
## off its own edge line), at most 0.8 m inside the circle.
static func _road_t(C: Vector2, R: float, rd: Array, cs: Array) -> void:
	for k in rd.size():
		var r: Dictionary = rd[k]
		var u: Vector2 = r["u"]
		var B: Vector2 = C + (r["o"] as Vector2)
		var nrm := Vector2(-u.y, u.x)
		var hw := float(r["hw"])
		var t := hw + 1.0
		for c in cs:
			if int(c["a"]) != k and int(c["b"]) != k:
				continue
			var other: Vector2 = rd[int(c["b"]) if int(c["a"]) == k else int(c["a"])]["u"]
			for p in (c["kerb"] as PackedVector2Array):
				var rel := p - B
				var along := rel.dot(u)
				if along <= 0.0 or (p - C).dot(u) < (p - C).dot(other):
					continue
				if absf(absf(rel.dot(nrm)) - hw) > 0.15:
					t = maxf(t, along + 0.6)
		r["t"] = minf(t, R - 0.8)

## Height context for a box (cached): the route samples near it and its side roads' tarmac triangles in
## a 2 m grid, for height().
static func _hctx(world: WorldData, b: Dictionary) -> Dictionary:
	var key := "jbox_h_%d" % int(round(float(b.get("s", 0.0)) * 10.0))
	if world.has_meta(key):
		return world.get_meta(key)
	var C := centre(b)
	var R := float(b["r"])
	var Rt := world.route
	var S := WorldData.ROUTE_STRIDE
	var i0 := int(float(b["s"]) / world.spacing)
	var idx := PackedInt32Array()
	for i in range(maxi(0, i0 - 45), mini(world.route_n, i0 + 46)):
		if Vector2(Rt[i * S] - C.x, Rt[i * S + 2] - C.y).length() < R + 14.0:
			idx.append(i)
	var tris := PackedVector3Array()
	var grid := {}
	var cols := world.junction_cols
	var st := world.junction_stride
	var V := world.junction_verts
	var lim := R + PAD + 3.0
	for arm in world.junction_arms:
		var rows := int(arm["rows"])
		var o := int(arm["offset"])
		if rows < 2 or cols < 4 or (o + rows * cols) * st > V.size():
			continue
		for r in rows - 1:
			var qc := (o + r * cols + (cols >> 1)) * st
			if Vector2(V[qc] - C.x, V[qc + 2] - C.y).length() > lim + 8.0:
				continue
			for c in range(1, cols - 2):
				var p := []
				for rc in [[r, c], [r, c + 1], [r + 1, c + 1], [r + 1, c]]:
					var q := (o + int(rc[0]) * cols + int(rc[1])) * st
					p.append(Vector3(V[q], V[q + 1], V[q + 2]))
				for tri in [[p[0], p[1], p[2]], [p[0], p[2], p[3]]]:
					var ti := tris.size() / 3
					tris.append(tri[0])
					tris.append(tri[1])
					tris.append(tri[2])
					var lo := Vector2(minf(tri[0].x, minf(tri[1].x, tri[2].x)), minf(tri[0].z, minf(tri[1].z, tri[2].z))) - Vector2(3, 3)
					var hi := Vector2(maxf(tri[0].x, maxf(tri[1].x, tri[2].x)), maxf(tri[0].z, maxf(tri[1].z, tri[2].z))) + Vector2(3, 3)
					for gx in range(int(floor(lo.x / 2.0)), int(floor(hi.x / 2.0)) + 1):
						for gz in range(int(floor(lo.y / 2.0)), int(floor(hi.y / 2.0)) + 1):
							var gk := Vector2i(gx, gz)
							if not grid.has(gk):
								grid[gk] = PackedInt32Array()
							(grid[gk] as PackedInt32Array).append(ti)
	var out := {"idx": idx, "tris": tris, "grid": grid}
	world.set_meta(key, out)
	return out

## Distance from p to triangle (a, b, c) on the ground, and the road's height at the nearest point of it: Vector2(d, y).
static func _tri_dist(p: Vector2, a: Vector3, b: Vector3, c: Vector3) -> Vector2:
	var A := Vector2(a.x, a.z)
	var B := Vector2(b.x, b.z)
	var Cc := Vector2(c.x, c.z)
	var v0 := B - A
	var v1 := Cc - A
	var v2 := p - A
	var den := v0.x * v1.y - v1.x * v0.y
	if absf(den) > 1e-9:
		var l1 := (v2.x * v1.y - v1.x * v2.y) / den
		var l2 := (v0.x * v2.y - v2.x * v0.y) / den
		if l1 >= 0.0 and l2 >= 0.0 and l1 + l2 <= 1.0:
			return Vector2(0.0, a.y + (b.y - a.y) * l1 + (c.y - a.y) * l2)
	var best := Vector2(1e9, a.y)
	for e in [[A, B, a.y, b.y], [B, Cc, b.y, c.y], [Cc, A, c.y, a.y]]:
		var e0: Vector2 = e[0]
		var ed: Vector2 = (e[1] as Vector2) - e0
		var f := clampf((p - e0).dot(ed) / maxf(ed.length_squared(), 1e-9), 0.0, 1.0)
		var d := (e0 + ed * f).distance_to(p)
		if d < best.x:
			best = Vector2(d, lerpf(float(e[2]), float(e[3]), f))
	return best

## Road height at p in a box: the route's own level (nearest point of the ribbon near the box, interpolated
## between samples), and off the ribbon the side road's own level where p is on or next to its tarmac (a
## side road climbing or dropping away left a step of up to 1.35 m at the circle: Demo Loop km 1.45).
static func height(world: WorldData, b: Dictionary, p: Vector2) -> float:
	if OS.get_environment("VELOSCAPE_OLD_BOX") == "1":
		return _height_old(world, b, p)
	var ctx := _hctx(world, b)
	var idx: PackedInt32Array = ctx["idx"]
	if idx.is_empty():
		return _height_old(world, b, p)
	var Rt := world.route
	var S := WorldData.ROUTE_STRIDE
	var best := 1e18
	var bi := -1
	for i in idx:
		var d := Vector2(Rt[i * S] - p.x, Rt[i * S + 2] - p.y).length_squared()
		if d < best:
			best = d
			bi = i
	var y: float = Rt[bi * S + 1]
	var hw: float = Rt[bi * S + 4]
	var dl := sqrt(best)
	for j in [bi - 1, bi]:
		if j < 0 or j + 1 >= world.route_n:
			continue
		var a := Vector2(Rt[j * S], Rt[j * S + 2])
		var ab := Vector2(Rt[(j + 1) * S], Rt[(j + 1) * S + 2]) - a
		var l2 := ab.length_squared()
		if l2 < 1e-6:
			continue
		var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
		var d := (a + ab * t).distance_to(p)
		if d <= dl + 1e-4:
			dl = d
			y = lerpf(Rt[j * S + 1], Rt[(j + 1) * S + 1], t)
			hw = lerpf(Rt[j * S + 4], Rt[(j + 1) * S + 4], t)
	var d_rib := dl - hw
	if d_rib < -0.2:
		return y
	var cell = (ctx["grid"] as Dictionary).get(Vector2i(int(floor(p.x / 2.0)), int(floor(p.y / 2.0))))
	if cell == null:
		return y
	var tris: PackedVector3Array = ctx["tris"]
	var near := Vector2(1e9, y)
	for ti in (cell as PackedInt32Array):
		var td := _tri_dist(p, tris[ti * 3], tris[ti * 3 + 1], tris[ti * 3 + 2])
		if td.x < near.x:
			near = td
			if td.x <= 0.0:
				break
	if near.x > 3.0:
		return y
	var w := smoothstep(-0.2, 1.5, d_rib) * (1.0 - smoothstep(0.5, 3.0, near.x))
	return lerpf(y, near.y, w)

## Direction 90 degrees to the left of travel f (x, z with +x east, +z south), or to the right where
## traffic keeps right: the side the inbound lane is on.
static func near_side(f: Vector2, keep_left: bool) -> Vector2:
	var l := Vector2(f.y, -f.x)
	return l if keep_left else -l

## Is the corner block on a built-up side of the route (it gets a pavement round its kerb)?
static func corner_town(world: WorldData, b: Dictionary, c: Dictionary) -> bool:
	var s := float(b["s"])
	var po := world.pose_at(s)
	var pos: Vector3 = po["pos"]
	var right: Vector3 = (po["flat_forward"] as Vector3).cross(Vector3.UP)
	var o: Vector2 = c["o"]
	var side := 1.0 if Vector3(o.x - pos.x, 0, o.y - pos.z).dot(right) > 0.0 else -1.0
	return world.zone_at(s, side) == WorldData.ZONE_TOWN

## Lengths of the straight runs at the start and at the end of a kerb line (x = start, y = end): how far
## the kerb stays within 12 cm of the line from its end towards the point 1.2 m along it. (Was: segments
## within 4 degrees of the first one, which the merged layout's kerbs - many short pieces, a little off
## line here and there - never passed, so no corner got its dropped kerbs.)
static func legs(kerb: PackedVector2Array) -> Vector2:
	if kerb.size() < 2:
		return Vector2.ZERO
	var rev := PackedVector2Array(kerb)
	rev.reverse()
	return Vector2(_leg(kerb), _leg(rev))

static func _leg(pts: PackedVector2Array) -> float:
	var n := pts.size()
	var p0 := pts[0]
	var k1 := 1
	while k1 < n - 1 and pts[k1].distance_to(p0) < 1.2:
		k1 += 1
	var d := (pts[k1] - p0).normalized()
	var nrm := Vector2(-d.y, d.x)
	var l := 0.0
	for k in range(1, n):
		var rel := pts[k] - p0
		if absf(rel.dot(nrm)) > 0.12 or rel.dot(d) < l - 0.05:
			break
		l = rel.dot(d)
	return l

## The box a route distance falls in (index), or -1.
static func box_at_s(world: WorldData, s: float, pad := 0.0) -> int:
	for k in world.junction_boxes.size():
		var b: Dictionary = world.junction_boxes[k]
		if absf(float(b["s"]) - s) < float(b["r"]) + pad:
			return k
	return -1

# ------------------------------------------------------------------ ground cover inside a box
## Ground cover in junction boxes (5 Dec 2026; owner's moorland junctions showed "a plain green patch with no heather
## round the kerbs": New file 1 km 7.11 / 10.61, Demo Loop km 12.30 by the bridge). hd_grass.gd and ground_cover.gd
## used to skip a box's whole circle (WorldData.in_box), which was right when the box's tarmac filled it. Since the
## merged layout the tarmac is only the real roads (`pieces`) and the rest of the circle is open ground, so now they
## ask here instead: inside a circle, something may grow anywhere except
## - on the tarmac pieces grown by COVER_LIP (the box verge band's worn lip at a country kerb, road.gd BOX_VERGE, and
##   a card's half width, so nothing hangs over the kerb) or COVER_WIDE for bigger things (3D plants, blade patches);
## - on or behind a town corner's kerbed pavement (COVER_PAVE out from its kerb).
## Built once per world (cover_prepare, from ground_cover.setup after road.gd has laid the boxes out), kept in world
## meta. Callers: cover_near() once per station, cover_box() / cover_ok() / cover_y() per card. In towns the callers
## still keep out of the whole circle (their verge strips follow the ribbon's pavement, which a box hides).
const COVER_LIP := 0.5
const COVER_WIDE := 1.0
const COVER_PAVE := 2.6
const COVER_CELL := 1.0       # m: grid for the country kerbs' verge bands (cover_y)
const COVER_BAND := 3.4       # m: how far out the verge band reaches (road.gd BOX_VERGE's last row)

## Work out what may grow in every box (once per world; cheap to call again).
static func cover_prepare(world: WorldData) -> void:
	if world.has_meta("jbox_cover"):
		return
	var out: Array = []
	for b in world.junction_boxes:
		out.append(_cover_box_data(world, b))
	world.set_meta("jbox_cover", out)

static func _cover_box_data(world: WorldData, b: Dictionary) -> Dictionary:
	var C := centre(b)
	var R := float(b["r"])
	var d := {"C": C, "r": R, "ok": false, "lip": [], "wide": [], "pave": [], "seg": PackedVector2Array(),
		"top": PackedFloat32Array(), "hang": PackedByteArray(), "grid": {}, "water": -INF}
	# a river under a bridge next to the box (Demo Loop km 12.30): its surface, so nothing grows on the bed below it
	for br in world.bridges:
		if absf(float(br.get("s", -1e9)) - float(b["s"])) < R + 40.0 and br.has("water_y"):
			d["water"] = maxf(float(d["water"]), float(br["water_y"]))
	var lay: Dictionary = layout(world, b)
	if not lay.has("merged"):
		return d          # the old layout (VELOSCAPE_OLD_BOX=1) fills the circle: nothing grows in it, as before
	d["ok"] = true
	for pc in lay["pieces"]:
		for key in ["lip", "wide"]:
			var grown := Geometry2D.offset_polygon(pc, COVER_LIP if key == "lip" else COVER_WIDE)
			var outers: Array = []
			var holes: Array = []
			for g in grown:
				if Geometry2D.is_polygon_clockwise(g):
					holes.append(g)
				else:
					outers.append(g)
			(d[key] as Array).append([outers, holes])
	var seg: PackedVector2Array = d["seg"]
	var top: PackedFloat32Array = d["top"]
	var hang: PackedByteArray = d["hang"]
	var grid: Dictionary = d["grid"]
	var lift := 0.012                              # road.gd _junction_boxes LIFT
	var lo_last := float((Road.BOX_VERGE[Road.BOX_VERGE.size() - 1] as Array)[2])
	for c in lay["corners"]:
		var kerb: PackedVector2Array = c["kerb"]
		if kerb.size() < 2:
			continue
		if corner_town(world, b, c):
			for g in Geometry2D.offset_polyline(kerb, COVER_PAVE, Geometry2D.JOIN_ROUND, Geometry2D.END_BUTT):
				if not Geometry2D.is_polygon_clockwise(g):
					(d["pave"] as Array).append(g)
			continue
		# a country kerb: its verge band (road.gd _box_merged) - the kerb's level and whether the band is left out
		# there (its outer edge would hang over ground far below: BOX_VERGE_HANG)
		var outs: PackedVector2Array = c["out"]
		var tops := PackedFloat32Array()
		var hangs := PackedByteArray()
		for k in kerb.size():
			var t := height(world, b, kerb[k]) + lift
			tops.append(t)
			var q := kerb[k] + outs[k] * COVER_BAND
			var g := world.height_at(q.x, q.y) - t - 0.12
			hangs.append(1 if g < lo_last - Road.BOX_VERGE_HANG else 0)
		for k in kerb.size() - 1:
			var si := seg.size() / 2
			seg.append(kerb[k])
			seg.append(kerb[k + 1])
			top.append(tops[k])
			top.append(tops[k + 1])
			hang.append(1 if (hangs[k] == 1 or hangs[k + 1] == 1) else 0)
			var lo := kerb[k].min(kerb[k + 1]) - Vector2.ONE * COVER_BAND
			var hi := kerb[k].max(kerb[k + 1]) + Vector2.ONE * COVER_BAND
			for gx in range(int(floor(lo.x / COVER_CELL)), int(floor(hi.x / COVER_CELL)) + 1):
				for gz in range(int(floor(lo.y / COVER_CELL)), int(floor(hi.y / COVER_CELL)) + 1):
					var key := Vector2i(gx, gz)
					if not grid.has(key):
						grid[key] = PackedInt32Array()
					var arr: PackedInt32Array = grid[key]
					arr.append(si)
					grid[key] = arr
	d["seg"] = seg            # (packed arrays are copied on write: put the filled ones back)
	d["top"] = top
	d["hang"] = hang
	return d

## The boxes whose circle comes within `reach` of point p (x, z): indices for cover_box(). Empty almost everywhere.
static func cover_near(world: WorldData, p: Vector2, reach: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	for k in world.junction_boxes.size():
		var b: Dictionary = world.junction_boxes[k]
		var rr := float(b["r"]) + reach
		if Vector2(float(b["x"]) - p.x, float(b["z"]) - p.y).length_squared() < rr * rr:
			out.append(k)
	return out

## The box (index, of those in `near`) whose circle holds (x, z), or -1 (then the usual roadside rules apply). The
## circle counts COVER_LIP wider, so a card just outside it does not hang over a box's tarmac that is wider than the
## ribbon there (cover_ok tests the grown pieces, which reach past the circle).
static func cover_box(world: WorldData, near: PackedInt32Array, x: float, z: float) -> int:
	for k in near:
		var b: Dictionary = world.junction_boxes[k]
		var dx := x - float(b["x"])
		var dz := z - float(b["z"])
		var r := float(b["r"]) + COVER_LIP
		if dx * dx + dz * dz < r * r:
			return k
	return -1

## Is (x, z) inside box k's circle itself (where the ribbon and its verge are not drawn: stand on cover_y's ground)?
static func cover_inside(world: WorldData, k: int, x: float, z: float) -> bool:
	var b: Dictionary = world.junction_boxes[k]
	var dx := x - float(b["x"])
	var dz := z - float(b["z"])
	return dx * dx + dz * dz < float(b["r"]) * float(b["r"])

## May ground cover stand at (x, z) inside box k? `wide`: things bigger than a grass card (COVER_WIDE clear of the tarmac).
static func cover_ok(world: WorldData, k: int, x: float, z: float, wide := false) -> bool:
	cover_prepare(world)
	var d: Dictionary = (world.get_meta("jbox_cover") as Array)[k]
	if not bool(d["ok"]):
		return false
	var p := Vector2(x, z)
	for grp in d["wide" if wide else "lip"]:
		var inside := false
		for g in grp[0]:
			if Geometry2D.is_point_in_polygon(p, g):
				inside = true
				break
		if inside:
			for h in grp[1]:
				if Geometry2D.is_point_in_polygon(p, h):
					inside = false
					break
		if inside:
			return false
	for g in d["pave"]:
		if Geometry2D.is_point_in_polygon(p, g):
			return false
	return true

## The ground's visible height at (x, z) inside box k, given the terrain's height there `g`: the box's verge band
## where that lies above the ground (a bank down from a kerb standing above the moor: New file 1 km 10.61), else g
## (also where the band is left out because the ground falls far away below it: the slope itself shows, New file 1
## km 7.12). NAN under the water of a river at a bridge beside the box (Demo Loop km 12.30): nothing grows on its bed.
static func cover_y(world: WorldData, k: int, x: float, z: float, g: float) -> float:
	cover_prepare(world)
	var d: Dictionary = (world.get_meta("jbox_cover") as Array)[k]
	if g < float(d["water"]) + 0.05:
		return NAN
	var cell = (d["grid"] as Dictionary).get(Vector2i(int(floor(x / COVER_CELL)), int(floor(z / COVER_CELL))))
	if cell == null:
		return g
	var seg: PackedVector2Array = d["seg"]
	var top: PackedFloat32Array = d["top"]
	var p := Vector2(x, z)
	var best := COVER_BAND
	var bi := -1
	var bt := 0.0
	for si in (cell as PackedInt32Array):
		var a := seg[si * 2]
		var ab := seg[si * 2 + 1] - a
		var f := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-9), 0.0, 1.0)
		var dist := (a + ab * f).distance_to(p)
		if dist < best:
			best = dist
			bi = si
			bt = lerpf(top[si * 2], top[si * 2 + 1], f)
	if bi < 0:
		return g
	if (d["hang"] as PackedByteArray)[bi] == 1:
		return g                 # no band drawn here (road.gd BOX_VERGE_HANG): the ground shows
	# the band's row heights (road.gd _box_merged): just under the ground, clamped between the row's two limits
	var rows: Array = Road.BOX_VERGE
	var lo := float(rows[rows.size() - 1][2])
	var hi := float(rows[rows.size() - 1][1])
	for j in rows.size() - 1:
		var r0: Array = rows[j]
		var r1: Array = rows[j + 1]
		if best <= float(r1[0]):
			var f := (best - float(r0[0])) / maxf(float(r1[0]) - float(r0[0]), 1e-6)
			lo = lerpf(float(r0[2]), float(r1[2]), f)
			hi = lerpf(float(r0[1]), float(r1[1]), f)
			break
	var band := bt + clampf(g - bt - 0.12, lo, hi)
	return maxf(g, band - 0.005)
