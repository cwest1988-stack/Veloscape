extends RefCounted
## V-014 square, lined banks (Chris, 19 Dec 2026: "can you line river banks and canal banks and make them more square").
## Canals, as Chris chose them: upright brick walls with flat stone coping, a gravel towpath on one side and a grass edge
## on the other, and the canal lifted to field level (the coping about 0.5 m above the water), still passing under its
## road bridge. Rivers and streams are in KINDS but not walled yet (walled = false): they keep today's ribbons.
## WorldData._load_banks makes one plan as a world loads, from water.json and the original terrain tiles:
##   plan:       splits walled lines where they cross visible lakes (the lake draws that water), lifts canal pounds to
##               field level under the caps of the road bridges over them, patches those bridges, and chains the walled
##               pieces into runs: mitred frames, coping heights (the road-side rule), towpath sides, wall breaks;
##   stamp_all:  a sparse height edit per terrain tile (WorldData.load_tile_heights applies it), a water and deck ceiling
##               merged into the road ceiling (terrain.gd: the shader's own window keeps every LOD under the meshes) and
##               the land-cover zones (patch_weights: a mud bed, no rock or forest on the strips);
##   stamp_base: the same profile on the 16 m base heights.
## bank_mesh.gd draws the walls, coping and strips from `runs`; water.gd the ribbons from the same frames.
## Read-only once load_world returns: scatter's worker threads call zone_at / strip_top_at / delta_grid.
## Build spec: V-014 SPEC sections 5.1-5.12 (canal part); its departures are noted where they are.

## kind -> its bank. walled: lined now (rivers and streams come next, by setting it). D: bed below the water; cope: coping
## width; sout: the flat strip behind the face; gravel: where a towpath's gravel ends; rise: coping above the water.
const KINDS := {
	"canal": {"rank": 3, "walled": true, "lift": true, "width": 7.0, "D": 1.1, "cope": 0.45, "sout": 3.6, "gravel": 2.90, "rise": 0.50},
	"river": {"rank": 2, "walled": false, "lift": false, "width": 10.0, "D": 1.3, "cope": 0.40, "sout": 3.2, "gravel": 0.0, "rise": 0.60},
	"stream": {"rank": 1, "walled": false, "lift": false, "width": 2.5, "D": 0.5, "cope": 0.40, "sout": 2.9, "gravel": 0.0, "rise": 0.40},
}
const PAD := 0.6              # the face stands width / 2 + PAD from the line: water_map.gd PAD, the drawn ribbon's edge
const COPE_T := 0.15          # coping slab thickness
const COPE_OVER := 0.05       # coping overhang over the water
const STRIP_DROP := 0.03      # strip top below the coping top
const GROUND_DROP := 0.12     # terrain under the coping and strips: this below the coping top
const WATER_CEIL := 0.08      # terrain under the water: at least this below the surface
const KC := 0.67              # the envelope past the strip: the ground may rise this steeply ...
const KF := 0.50              # ... or fall this steeply from the strip's edge
const REACH := 16.0           # m past the strip the envelope reaches
const GUARD := 2              # texels: no deck ceiling this near a road texel (it would pull the verge down)
const JOIN_EPS := 3.0
const MIN_RUN := 12.0
const POUND_MIN := 200.0
const POUND_GRAD := 0.0015
const POUND_RANGE := 0.5
const ROAD_REACH := 4.0       # the road-side rule looks this far past the strip
const ROAD_RAISE := 3.0
const SLOPE := 0.4            # coping slope limit along a run (m per m): wing walls at bridges
const S_FLOOR := 2.9
const MITRE_MAX := 1.15
const CELL := 32.0
const PIN := 0.5              # a texel whose road ceiling is within this of its ground is the road's: never edited
const END_FREE := 0           # a box end: an end wall with coping, the strip wrapped round it
const END_OPEN := 1           # the water goes on (into a lake, past the tiles): a flat cap, the trench carried on
enum { Z_NONE, Z_ENV, Z_GRASS, Z_GRAVEL, Z_COPING, Z_WATER }

## Stone coping tints by the building stone there (world.regions.stone_at; HdWalls families)
const COPE_TINT := {"lime": Color("b9b5a8"), "cots": Color("c9b48a"), "grit": Color("a59a80"), "sand": Color("a8977a"),
	"slate": Color("4d575c"), "granite": Color("8e8c88"), "redsand": Color("8a5848"), "whin": Color("4a4844")}
const COPE_DEFAULT := Color("a8a294")
## Regions where canals were built of Staffordshire blue engineering brick
const BLUE_REGIONS := ["west_midlands_marches", "north_staffs_edge"]

const WaterMap := preload("res://scripts/water_map.gd")

## Runs: {kind, P, W (levels), cum, D (segment directions), T (vertex tangents), M (mitre vectors: P + M * e is e m from
## both segment lines), rw, bed, cope, gravel, C: [side 0, side 1] coping tops, S: [..] strip widths, tow (towpath side),
## ends: [END_*, END_*], keep: [side 0, side 1] wall pieces as [[s0, s1], ...] along cum, arms (per segment), tint, blue}.
## Side 0 is on the left of the run direction in x / z (n = (-d.z, d.x)).
var runs: Array = []
var pounds: Array = []
var stats := {}
## Vector2i tile -> {idx: PackedInt32Array, h, h_old, cw: PackedFloat32Array, zone: PackedByteArray}
var tiles := {}
var _grid := {}               # Vector2i cell -> PackedInt32Array (run << 16 | segment)
var _ts := 512.0
var _res := 2.0
var _n := 257
var _dir := ""
var _hi := {}
var _g := {}                  # original heights per tile (freed after stamping)
var _c := {}                  # road ceilings per tile ([] = none)
var _lakes: WaterMap = null   # the lakes alone (visible-lake test)

# --------------------------------------------------------------------------------------------------------- plan
## Plan the banks for water.json's contents `raw` (left as it is). Returns the water as the game now draws it: walled
## kinds split at visible lakes (parts in them "skip": true), pound levels lifted (when `lift`), pieces drawn by a run
## carry "run": its index. Every entry has "src": its water.json index.
func plan(world, raw: Dictionary, lift := true) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	_ts = world.tile_size
	_res = world.hi_res
	_n = world.hi_n
	_dir = world.dir
	_hi = world.hi_tiles
	stats = {"lake_skip": 0.0, "pounds": 0, "lifted": [], "runs": 0, "km": 0.0, "breaks": 0, "ends": [0, 0], "short": 0}
	var data: Dictionary = raw.duplicate(true)
	_lakes = WaterMap.new()
	_lakes.build({"lakes": data.get("lakes", [])})
	var rivers: Array = data.get("rivers", [])
	var out: Array = []
	for ri in rivers.size():
		var rv: Dictionary = rivers[ri]
		rv["src"] = ri
		var kd: Dictionary = KINDS.get(str(rv.get("kind", "")), {})
		if kd.is_empty() or not bool(kd["walled"]) or (rv.get("pts", []) as Array).size() < 2:
			out.append(rv)
			continue
		for part in _split_at_lakes(rv["pts"]):
			var e := {"kind": rv["kind"], "width": float(rv.get("width", kd["width"])), "pts": part["pts"], "src": ri,
				"skip": part["skip"]}
			if part["skip"]:
				stats["lake_skip"] += _plen(part["pts"])
			out.append(e)
	data["rivers"] = out
	if lift and int(raw.get("banks", 0)) == 0:
		_pounds(world, out)
	_runs(world, out)
	stats["plan_ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	return data

## A line's points ([x, z, y]) cut where it crosses the edge of a visible lake: [{pts, skip}], skip = in the lake.
func _split_at_lakes(pts: Array) -> Array:
	var parts: Array = []
	var cur: Array = [pts[0]]
	var cf := _vis_lake_pt(pts[0])
	for k in range(1, pts.size()):
		var a: Array = pts[k - 1]
		var b: Array = pts[k]
		var steps := maxi(1, ceili(Vector2(a[0], a[1]).distance_to(Vector2(b[0], b[1]))))
		var prev := 0.0
		for s in range(1, steps + 1):
			var t := float(s) / float(steps)
			if _vis_lake_pt(_lerp_pt(a, b, t)) != cf:
				var lo := prev
				var hi := t
				for _i in 5:
					var m := (lo + hi) * 0.5
					if _vis_lake_pt(_lerp_pt(a, b, m)) == cf:
						lo = m
					else:
						hi = m
				var q := _lerp_pt(a, b, (lo + hi) * 0.5)
				cur.append(q)
				parts.append({"pts": cur, "skip": cf})
				cur = [q]
				cf = not cf
			prev = t
		cur.append(b)
	parts.append({"pts": cur, "skip": cf})
	return parts

static func _lerp_pt(a: Array, b: Array, t: float) -> Array:
	return [lerpf(a[0], b[0], t), lerpf(a[1], b[1], t), lerpf(a[2], b[2], t)]

static func _plen(pts: Array) -> float:
	var s := 0.0
	for k in range(1, pts.size()):
		s += Vector2(pts[k][0], pts[k][1]).distance_to(Vector2(pts[k - 1][0], pts[k - 1][1]))
	return s

func _vis_lake_pt(p: Array) -> bool:
	return _vis_lake(float(p[0]), float(p[1]))

## In a lake whose water shows: inside its outline where the original ground lies below its level.
func _vis_lake(x: float, z: float) -> bool:
	if _lakes == null or _lakes.is_empty():
		return false
	var lv := _lakes.level_at(x, z)
	if is_nan(lv):
		return false
	var g := _ground(x, z)
	return not is_nan(g) and g < lv - 0.05

## Pieces (point arrays) whose ends meet within JOIN_EPS, chained in entry order: per chain [[piece, reversed], ...].
static func _chain(plist: Array) -> Array:
	var used := {}
	var chains: Array = []
	for i in plist.size():
		if used.has(i):
			continue
		used[i] = true
		var ch: Array = [[i, false]]
		for way in [1, -1]:
			while true:
				var end := _chain_end(plist, ch, way)
				var best := -1
				var rev := false
				for j in plist.size():
					if used.has(j):
						continue
					var p: Array = plist[j]
					if end.distance_to(Vector2(p[0][0], p[0][1])) <= JOIN_EPS:
						best = j
						rev = way == -1
						break
					if end.distance_to(Vector2(p[-1][0], p[-1][1])) <= JOIN_EPS:
						best = j
						rev = way == 1
						break
				if best < 0:
					break
				used[best] = true
				if way == 1:
					ch.append([best, rev])
				else:
					ch.push_front([best, rev])
		chains.append(ch)
	return chains

static func _chain_end(plist: Array, ch: Array, way: int) -> Vector2:
	var c: Array = ch[-1] if way == 1 else ch[0]
	var p: Array = plist[c[0]]
	var q: Array = (p[0] if c[1] else p[-1]) if way == 1 else (p[-1] if c[1] else p[0])
	return Vector2(q[0], q[1])

## A chain's points in order, the shared point at each join once.
static func _chain_pts(plist: Array, ch: Array) -> Array:
	var out: Array = []
	for c in ch:
		var p: Array = (plist[c[0]] as Array).duplicate()
		if c[1]:
			p.reverse()
		for k in p.size():
			if k == 0 and not out.is_empty() and Vector2(out[-1][0], out[-1][1]).distance_to(Vector2(p[0][0], p[0][1])) < 0.5:
				continue
			out.append(p[k])
	return out

## 5.2 Canal pounds: chained canal pieces at least POUND_MIN long and level enough are lifted to field level (L = F - rise,
## F the 25th percentile of the field heights beside them), no lower than their highest builder level and no higher than
## the caps of the bridges over them (the builder's own headroom rule) or that level + 4 m. Bridges they pass under get
## the new water and bed levels (furniture.gd builds the arch from them).
func _pounds(world, out: Array) -> void:
	# (a line wholly in visible lakes is lake water, not part of a pound: only the lake parts of lines mostly outside
	# them chain on, so a pound runs across a short stretch of lake: Sogocycle r9, 15 m)
	var outside := {}
	for e in out:
		if e.has("skip") and not bool(e["skip"]):
			outside[int(e["src"])] = true
	var plist: Array = []
	var idx: Array = []
	for i in out.size():
		var kd: Dictionary = KINDS.get(str(out[i].get("kind", "")), {})
		if not kd.is_empty() and bool(kd["walled"]) and bool(kd["lift"]) and out[i].has("skip") and outside.has(int(out[i]["src"])):
			plist.append(out[i]["pts"])
			idx.append(i)
	for ch in _chain(plist):
		var total := 0.0
		var level_ok := true
		var floor_y := -INF
		var verts := PackedVector2Array()
		var srcs: Array = []
		var width := 7.0
		var per_src := {}               # water.json entry -> [length, lowest, highest] (the level test is per entry)
		for c in ch:
			var p: Array = plist[c[0]]
			var e: Dictionary = out[idx[c[0]]]
			width = float(e.get("width", 7.0))
			var src := int(e["src"])
			if not srcs.has(src):
				srcs.append(src)
			var ln := _plen(p)
			total += ln
			var acc: Array = per_src.get(src, [0.0, INF, -INF])
			acc[0] += ln
			for q in p:
				acc[1] = minf(acc[1], float(q[2]))
				acc[2] = maxf(acc[2], float(q[2]))
				verts.append(Vector2(q[0], q[1]))
			per_src[src] = acc
			floor_y = maxf(floor_y, acc[2])
		for src in per_src:
			var acc: Array = per_src[src]
			if acc[2] - acc[1] > POUND_RANGE and (acc[2] - acc[1]) / maxf(acc[0], 1.0) > POUND_GRAD:
				level_ok = false
		srcs.sort()
		var rec := {"src": srcs, "length": total, "floor": floor_y, "lifted": false}
		pounds.append(rec)
		if total < POUND_MIN or not level_ok:
			rec["why"] = "short" if total < POUND_MIN else "not level"
			continue
		var rw := width * 0.5 + PAD
		var fs: Array = []
		for k in verts.size():
			var a := verts[maxi(k - 1, 0)]
			var b := verts[mini(k + 1, verts.size() - 1)]
			var d := (b - a).normalized()
			var nrm := Vector2(-d.y, d.x)
			var samp: Array = []
			for sg in [-1.0, 1.0]:
				for du in [4.0, 6.0, 8.0, 10.0]:
					var q: Vector2 = verts[k] + nrm * sg * (rw + du)
					var g := _ground(q.x, q.y)
					if is_nan(g) or world.on_road(q.x, q.y, 3.0) or _pinned(q.x, q.y) or _vis_lake(q.x, q.y):
						continue
					samp.append(g)
			if samp.size() >= 3:
				fs.append(_pct(samp, 0.30))
		if fs.size() < 3:
			rec["why"] = "no field"
			continue
		var F := _pct(fs, 0.25)
		var rise: float = KINDS["canal"]["rise"]
		var cap := floor_y + 4.0
		var head := 2.2 + 0.08 * width
		var capped: Array = []
		for b in world.bridges:
			if str(b.get("kind", "")) != "canal":
				continue
			var pos: Vector3 = world.pose_at(float(b["s"]))["pos"]
			if _near(verts, Vector2(pos.x, pos.z), 15.0):
				cap = minf(cap, float(b["road_y"]) - head)
				capped.append(b)
		var arm_caps: Array = []
		var V: PackedFloat32Array = world.junction_verts
		var cols: int = world.junction_cols
		var stv: int = world.junction_stride
		for arm in world.junction_arms:
			if not arm.has("bridges"):
				continue
			var rows := int(arm["rows"])
			var o := int(arm["offset"])
			if rows < 2 or (o + rows * cols) * stv > V.size():
				continue
			for br in arm["bridges"]:
				var ylo := INF
				var hit := false
				for r in rows:
					var w := V[(o + r * cols) * stv + 4]
					if w < float(br[0]) - 1.5 or w > float(br[1]) + 1.5:
						continue
					var bb := (o + r * cols + cols / 2) * stv
					ylo = minf(ylo, V[bb + 1])
					if _near(verts, Vector2(V[bb], V[bb + 2]), rw + 3.0):
						hit = true
				if hit and ylo < INF:
					cap = minf(cap, ylo - head)
					arm_caps.append(br)
		rec["F"] = F
		rec["cap"] = cap
		if cap < floor_y - 0.05:
			rec["why"] = "capped below its own level"
			continue
		var L := floorf(clampf(F - rise, floor_y, cap) * 100.0) / 100.0
		rec["L"] = L
		rec["lifted"] = true
		for c in ch:
			for q in plist[c[0]]:
				q[2] = L
		for b in capped:
			b["water_y"] = L
			b["bed_y"] = L - float(KINDS["canal"]["D"])
		for br in arm_caps:
			br[2] = L
		stats["pounds"] += 1
		(stats["lifted"] as Array).append(L)

static func _near(verts: PackedVector2Array, p: Vector2, r: float) -> bool:
	var r2 := r * r
	for k in range(1, verts.size()):
		var a := verts[k - 1]
		var ab := verts[k] - a
		var l2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0) if l2 > 0.0 else 0.0
		if p.distance_squared_to(a + ab * t) <= r2:
			return true
	return false

static func _pct(vals: Array, q: float) -> float:
	var v := vals.duplicate()
	v.sort()
	var f := q * float(v.size() - 1)
	var i := floori(f)
	return lerpf(float(v[i]), float(v[mini(i + 1, v.size() - 1)]), f - float(i))

## 5.4-5.6 Runs: the unskipped pieces of each walled kind chained; shorter than MIN_RUN keep their plain ribbon.
func _runs(world, out: Array) -> void:
	for kind in KINDS:
		if not bool(KINDS[kind]["walled"]):
			continue
		var plist: Array = []
		var idx: Array = []
		for i in out.size():
			if str(out[i].get("kind", "")) == kind and out[i].has("skip") and not bool(out[i]["skip"]):
				plist.append(out[i]["pts"])
				idx.append(i)
		for ch in _chain(plist):
			var pts := _chain_pts(plist, ch)
			if pts.size() < 2 or _plen(pts) < MIN_RUN:
				stats["short"] += 1
				continue
			var r := _make_run(world, pts, kind, float(out[idx[ch[0][0]]].get("width", KINDS[kind]["width"])), out, idx, ch)
			for c in ch:
				out[idx[c[0]]]["run"] = runs.size()
			runs.append(r)
			stats["runs"] += 1
			stats["km"] += float(r["cum"][-1]) / 1000.0
	# the segment grid (zone_at, strip_top_at, stamp_base)
	for ri in runs.size():
		var r: Dictionary = runs[ri]
		var P: PackedVector2Array = r["P"]
		for k in P.size() - 1:
			var box := _seg_box(r, k)
			for cz in range(floori(box.position.y / CELL), floori(box.end.y / CELL) + 1):
				for cx in range(floori(box.position.x / CELL), floori(box.end.x / CELL) + 1):
					var c := Vector2i(cx, cz)
					var lst: PackedInt32Array = _grid.get(c, PackedInt32Array())
					lst.append((ri << 16) | k)
					_grid[c] = lst

func _make_run(world, pts: Array, kind: String, width: float, out: Array, idx: Array, ch: Array) -> Dictionary:
	var kd: Dictionary = KINDS[kind]
	var n := pts.size()
	var P := PackedVector2Array()
	var W := PackedFloat32Array()
	for q in pts:
		P.append(Vector2(q[0], q[1]))
		W.append(float(q[2]))
	var cum := PackedFloat32Array([0.0])
	var D := PackedVector2Array()
	for k in range(1, n):
		cum.append(cum[k - 1] + P[k].distance_to(P[k - 1]))
		D.append((P[k] - P[k - 1]).normalized())
	var T := PackedVector2Array()
	var M := PackedVector2Array()
	for k in n:
		var da := D[maxi(k - 1, 0)]
		var db := D[mini(k, n - 2)]
		var t := (da + db).normalized()
		if t.length_squared() < 0.5:
			t = db
		T.append(t)
		var nv := Vector2(-t.y, t.x)
		M.append(nv / clampf(nv.dot(Vector2(-db.y, db.x)), 1.0 / MITRE_MAX, 1.0))
	var rw := width * 0.5 + PAD
	var sout: float = kd["sout"]
	var r := {"kind": kind, "P": P, "W": W, "cum": cum, "D": D, "T": T, "M": M, "rw": rw, "bed": float(kd["D"]),
		"cope": float(kd["cope"]), "gravel": float(kd["gravel"]), "sout": sout, "tow": -1}
	# 5.5 copings: the canal's rise; the road-side rule (up to the road's ground where it comes near, the strip narrowed
	# to stop short of it); the slope limit along the run (wing walls)
	var C: Array = []
	var S: Array = []
	for side in 2:
		var cs := PackedFloat32Array()
		var ss := PackedFloat32Array()
		var sg := 1.0 if side == 0 else -1.0
		for k in n:
			var c0 := W[k] + float(kd["rise"])
			var nu := Vector2(-T[k].y, T[k].x) * sg
			var gmax := -INF
			var dmin := INF
			var du := 0.0
			while du <= sout + ROAD_REACH + 0.001:
				for al in [-2.0, 0.0, 2.0]:
					var q: Vector2 = P[k] + nu * (rw + du) + T[k] * al
					if _pinned(q.x, q.y):
						gmax = maxf(gmax, _ground(q.x, q.y))
						dmin = minf(dmin, du)
				du += 0.5
			if gmax > -INF:
				cs.append(clampf(gmax + 0.03, c0, c0 + ROAD_RAISE))
				ss.append(clampf(dmin - 0.3, S_FLOOR, sout))
			else:
				cs.append(c0)
				ss.append(sout)
		for k in range(1, n):
			cs[k] = maxf(cs[k], cs[k - 1] - SLOPE * (cum[k] - cum[k - 1]))
		for k in range(n - 2, -1, -1):
			cs[k] = maxf(cs[k], cs[k + 1] - SLOPE * (cum[k + 1] - cum[k]))
		C.append(cs)
		S.append(ss)
	r["C"] = C
	r["S"] = S
	# side roads near each segment (wall breaks, towpath room)
	var arms: Array = []
	for k in n - 1:
		var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1]).grow(rw + sout + 13.0)
		var near: Array = []
		for a in world._arm_polys:
			if (a["rect"] as Rect2).intersects(box):
				near.append(a)
		arms.append(near)
	r["arms"] = arms
	# 5.6 the towpath on the side with more room (the road side is cramped); ties to side 0. Departure: one side per run
	# (the spec scores each stretch between bridge breaks, with hysteresis).
	if float(kd["gravel"]) > 0.0:
		var score := [0.0, 0.0]
		for side in 2:
			var sg := 1.0 if side == 0 else -1.0
			for k in n:
				var nu := Vector2(-T[k].y, T[k].x) * sg
				var free := 12.0
				var du := 0.5
				var near: Array = arms[mini(k, n - 2)]
				while du < 12.0:
					var q: Vector2 = P[k] + nu * (rw + du)
					if _pinned(q.x, q.y) or (not near.is_empty() and world.on_arms(near, q.x, q.y)) or _vis_lake(q.x, q.y):
						free = du
						break
					du += 0.5
				score[side] += free
		r["tow"] = 0 if score[0] >= score[1] else 1
		r["score"] = score
	# ends: open where the water goes on (another water's end there, a visible lake, off the tiles), else a box end
	var ends: Array = []
	for e in [0, n - 1]:
		var p := P[e]
		var open := _vis_lake(p.x + 3.0, p.y) or _vis_lake(p.x - 3.0, p.y) or _vis_lake(p.x, p.y + 3.0) or _vis_lake(p.x, p.y - 3.0)
		for dx in [-20.0, 20.0]:
			for dz in [-20.0, 20.0]:
				if not _hi.has(Vector2i(floori((p.x + dx) / _ts), floori((p.y + dz) / _ts))):
					open = true
		if not open:
			for i in out.size():
				var oth: Array = out[i].get("pts", [])
				if oth.size() < 2 or idx.has(i) and _in_chain(idx.find(i), ch):
					continue
				if p.distance_to(Vector2(oth[0][0], oth[0][1])) <= JOIN_EPS or p.distance_to(Vector2(oth[-1][0], oth[-1][1])) <= JOIN_EPS:
					open = true
					break
		if not open:
			var corr = world.manifest.get("terrain", {}).get("corridor", 580.0)
			var corr_m := float(corr) if typeof(corr) in [TYPE_FLOAT, TYPE_INT] else 580.0
			var best := INF
			for i in range(0, world.route_n, 3):
				var b: int = i * 8
				best = minf(best, p.distance_squared_to(Vector2(world.route[b], world.route[b + 2])))
			if sqrt(best) > corr_m - 20.0:
				open = true
		ends.append(END_OPEN if open else END_FREE)
		stats["ends"][0 if not open else 1] += 1
	r["ends"] = ends
	# 5.4.3 wall breaks: no wall, coping or strip on the road (its edge + 0.7 m: the bridge's spandrel face), on a side
	# road, or in a visible lake; tested every 0.5 m along each face, each boundary found to 0.03 m
	var keep: Array = []
	for side in 2:
		var sg := 1.0 if side == 0 else -1.0
		var pieces: Array = []
		var s := 0.0
		var total := cum[n - 1]
		var blocked := _blocked(world, r, 0.0, sg)
		var start := 0.0 if not blocked else -1.0
		while s < total:
			var s2 := minf(s + 0.5, total)
			var b2 := _blocked(world, r, s2, sg)
			if b2 != blocked:
				var lo := s
				var hi := s2
				for _i in 4:
					var m := (lo + hi) * 0.5
					if _blocked(world, r, m, sg) == blocked:
						lo = m
					else:
						hi = m
				var edge := (lo + hi) * 0.5
				if blocked:
					start = edge
				else:
					pieces.append([start, edge])
					stats["breaks"] += 1
				blocked = b2
			s = s2
		if not blocked:
			pieces.append([start, total])
		keep.append(pieces)
	r["keep"] = keep
	# brick and coping by place
	var mid := P[n / 2]
	r["tint"] = COPE_DEFAULT
	r["blue"] = false
	if world.regions != null:
		r["tint"] = COPE_TINT.get(str(world.regions.stone_at(mid.x, mid.y)), COPE_DEFAULT)
		r["blue"] = str(world.regions.region_at(mid.x, mid.y).get("id", "")) in BLUE_REGIONS
	return r

static func _in_chain(i: int, ch: Array) -> bool:
	for c in ch:
		if int(c[0]) == i:
			return true
	return false

## Is the wall face at distance s along run r, on side sg, broken (road, side road, lake)?
func _blocked(world, r: Dictionary, s: float, sg: float) -> bool:
	var f := frame_at(r, s)
	var k: int = f[0]
	var p: Vector2 = f[1] + (f[2] as Vector2) * sg * float(r["rw"])
	if world.on_road(p.x, p.y, 0.5):
		return true
	var near: Array = r["arms"][mini(k, (r["arms"] as Array).size() - 1)]
	if not near.is_empty():
		for o in [Vector2.ZERO, Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
			if world.on_arms(near, p.x + o.x, p.y + o.y):
				return true
	return _vis_lake(p.x, p.y)

## The frame at distance s along run r: [segment, centre, mitre vector, t along the segment].
static func frame_at(r: Dictionary, s: float) -> Array:
	var cum: PackedFloat32Array = r["cum"]
	var n := cum.size()
	var k := clampi(cum.bsearch(s, true) - 1, 0, n - 2)
	var t := clampf((s - cum[k]) / maxf(cum[k + 1] - cum[k], 1e-6), 0.0, 1.0)
	var P: PackedVector2Array = r["P"]
	var M: PackedVector2Array = r["M"]
	return [k, P[k].lerp(P[k + 1], t), M[k].lerp(M[k + 1], t), t]

## The box a segment's profile reaches (its strip, the envelope, the box end).
func _seg_box(r: Dictionary, k: int) -> Rect2:
	var P: PackedVector2Array = r["P"]
	var M: PackedVector2Array = r["M"]
	var D: PackedVector2Array = r["D"]
	var reach := float(r["rw"]) + float(r["sout"]) + REACH + 0.5
	var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1])
	for q in [P[k] + M[k] * reach, P[k] - M[k] * reach, P[k + 1] + M[k + 1] * reach, P[k + 1] - M[k + 1] * reach]:
		box = box.expand(q)
	var nv := Vector2(-D[k].y, D[k].x) * reach
	if k == 0:
		box = box.expand(P[0] - D[0] * reach + nv).expand(P[0] - D[0] * reach - nv)
	if k == P.size() - 2:
		box = box.expand(P[k + 1] + D[k] * reach + nv).expand(P[k + 1] + D[k] * reach - nv)
	return box.grow(1.0)

## Where p lies against segment k of run ri: [du (from the face, + away from the water), side, t], or [] when p belongs
## to another segment's slab (the slabs are bounded by the mitre lines, so du is exact against the mitred walls).
func measure(ri: int, k: int, p: Vector2) -> Array:
	var r: Dictionary = runs[ri]
	var P: PackedVector2Array = r["P"]
	var last := P.size() - 2
	var T: PackedVector2Array = r["T"]
	var a := P[k]
	if k > 0 and (p - a).dot(T[k]) < 0.0:
		return []
	if k < last and (p - P[k + 1]).dot(T[k + 1]) >= 0.0:
		return []
	var d: Vector2 = r["D"][k]
	var ln: float = r["cum"][k + 1] - r["cum"][k]
	var ap := p - a
	var al := ap.dot(d)
	var e := ap.x * -d.y + ap.y * d.x
	var du := absf(e) - float(r["rw"])
	var reach := float(r["sout"]) + REACH
	if k == 0 and al < 0.0:
		if int(r["ends"][0]) == END_FREE:
			du = maxf(du, -al)
		elif -al > reach:
			return []
	if k == last and al > ln:
		if int(r["ends"][1]) == END_FREE:
			du = maxf(du, al - ln)
		elif al - ln > reach:
			return []
	return [du, 0 if e >= 0.0 else 1, clampf(al / maxf(ln, 1e-6), 0.0, 1.0)]

## The bank zone at (x, z) (Z_*: water, coping, gravel, grass; Z_NONE elsewhere, the envelope included).
func zone_at(x: float, z: float) -> int:
	var lst = _grid.get(Vector2i(floori(x / CELL), floori(z / CELL)))
	if lst == null:
		return Z_NONE
	var p := Vector2(x, z)
	var zone := Z_NONE
	for code: int in lst:
		var ri := code >> 16
		var k := code & 0xffff
		var m := measure(ri, k, p)
		if m.is_empty():
			continue
		zone = maxi(zone, _zone_of(runs[ri], k, m))
	return zone

func _zone_of(r: Dictionary, k: int, m: Array) -> int:
	var du: float = m[0]
	if du < 0.0:
		return Z_WATER
	var side: int = m[1]
	var s := lerpf(r["S"][side][k], r["S"][side][k + 1], m[2])
	if du > s:
		return Z_NONE
	if du <= float(r["cope"]):
		return Z_COPING
	if side == int(r["tow"]) and du <= float(r["gravel"]):
		return Z_GRAVEL
	return Z_GRASS

## The top of the coping or strip at (x, z) (NAN off them).
func strip_top_at(x: float, z: float) -> float:
	var lst = _grid.get(Vector2i(floori(x / CELL), floori(z / CELL)))
	if lst == null:
		return NAN
	var p := Vector2(x, z)
	var best := NAN
	var bdu := INF
	for code: int in lst:
		var ri := code >> 16
		var k := code & 0xffff
		var m := measure(ri, k, p)
		if m.is_empty() or float(m[0]) >= bdu:
			continue
		var r: Dictionary = runs[ri]
		var zn := _zone_of(r, k, m)
		if zn == Z_NONE or zn == Z_WATER:
			continue
		bdu = m[0]
		var c := lerpf(r["C"][m[1]][k], r["C"][m[1]][k + 1], m[2])
		best = c if zn == Z_COPING else c - STRIP_DROP
	return best

# -------------------------------------------------------------------------------------------------------- stamp
## 5.7 The ground stamp, tile by tile; then the 3 x 3 water / deck ceiling and road ceiling baked into the heights so
## height_at matches the drawn ground at LOD 0. Departure: one thread (Sogocycle's canal stamps in well under a second).
func stamp_all(world) -> void:
	var t0 := Time.get_ticks_usec()
	var per := {}
	for ri in runs.size():
		var r: Dictionary = runs[ri]
		for k in (r["P"] as PackedVector2Array).size() - 1:
			var box := _seg_box(r, k)
			for tj in range(floori(box.position.y / _ts), floori(box.end.y / _ts) + 1):
				for ti in range(floori(box.position.x / _ts), floori(box.end.x / _ts) + 1):
					var ij := Vector2i(ti, tj)
					if not _hi.has(ij):
						continue
					if not per.has(ij):
						per[ij] = []
					(per[ij] as Array).append([ri, k, box])
	var keys: Array = per.keys()
	keys.sort()
	var cws := {}
	var zns := {}
	var mids := {}
	for ij in keys:
		mids[ij] = _stamp_tile(ij, per[ij])
		cws[ij] = mids[ij]["cw"]
		zns[ij] = mids[ij]["zone"]
	var nt := 0
	var env := 0
	for ij in keys:
		var md: Dictionary = mids[ij]
		var list: PackedInt32Array = md["list"]
		var h: PackedFloat32Array = md["h"]
		var zone: PackedByteArray = md["zone"]
		var cw: PackedFloat32Array = md["cw"]
		var g := _tile_g(ij)
		var oi: int = ij.x * (_n - 1)
		var oj: int = ij.y * (_n - 1)
		var idx := PackedInt32Array()
		var hn := PackedFloat32Array()
		var ho := PackedFloat32Array()
		var zs := PackedByteArray()
		var cs := PackedFloat32Array()
		var hd := PackedFloat32Array()
		for t in list:
			var i := t % _n
			var j := t / _n
			var v := h[t]
			var vd := h[t]        # the same without the water's ceiling (dry_heights: what bank_mesh's aprons follow)
			for dj in range(-1, 2):
				for di in range(-1, 2):
					var ii := i + di
					var jj := j + dj
					var cv: float
					var rv: float
					var wet: bool
					if ii >= 0 and jj >= 0 and ii < _n and jj < _n:
						cv = cw[jj * _n + ii]
						rv = _ct(oi + ii, oj + jj)
						wet = zone[jj * _n + ii] == Z_WATER
					else:
						cv = _cw_at(cws, oi + ii, oj + jj)
						rv = _ct(oi + ii, oj + jj)
						wet = _wet_at(zns, oi + ii, oj + jj)
					v = minf(v, minf(cv, rv))
					vd = minf(vd, rv if wet else minf(cv, rv))
			var z := zone[t]
			if absf(v - g[t]) > 0.001 or z != Z_NONE or cw[t] < INF:
				idx.append(t)
				hn.append(v)
				ho.append(g[t])
				zs.append(z)
				cs.append(cw[t])
				hd.append(vd)
				if z == Z_ENV:
					env += 1
		tiles[ij] = {"idx": idx, "h": hn, "h_old": ho, "zone": zs, "cw": cs, "hd": hd}
		nt += idx.size()
	stats["tiles"] = tiles.size()
	stats["texels"] = nt
	stats["env"] = env
	stats["stamp_ms"] = (Time.get_ticks_usec() - t0) / 1000.0

## One tile: fold every segment's profile into each texel (min / max only, so order does not matter), then its height,
## zone and ceiling. Returns {list (touched texels), h, zone, cw (dense, INF = none)}.
func _stamp_tile(ij: Vector2i, segs: Array) -> Dictionary:
	var nn := _n * _n
	var forced := PackedFloat32Array()
	forced.resize(nn)
	forced.fill(INF)
	var lo := PackedFloat32Array()
	lo.resize(nn)
	lo.fill(-INF)
	var up := PackedFloat32Array()
	up.resize(nn)
	up.fill(INF)
	var cww := PackedFloat32Array()
	cww.resize(nn)
	cww.fill(INF)
	var cwd := PackedFloat32Array()
	cwd.resize(nn)
	cwd.fill(INF)
	var zone := PackedByteArray()
	zone.resize(nn)
	var mark := PackedByteArray()
	mark.resize(nn)
	var list := PackedInt32Array()
	var ox := ij.x * _ts
	var oz := ij.y * _ts
	for sg in segs:
		var ri: int = sg[0]
		var k: int = sg[1]
		var box: Rect2 = sg[2]
		var r: Dictionary = runs[ri]
		var W: PackedFloat32Array = r["W"]
		var P: PackedVector2Array = r["P"]
		var T: PackedVector2Array = r["T"]
		var bed: float = r["bed"]
		var cope: float = r["cope"]
		var grav: float = r["gravel"]
		var tow: int = r["tow"]
		var rw: float = r["rw"]
		var reach: float = float(r["sout"]) + REACH
		# (measure() written out: ~700k texels of segment boxes on the Sogocycle canal)
		var a := P[k]
		var b := P[k + 1]
		var ta := T[k]
		var tb := T[k + 1]
		var d: Vector2 = r["D"][k]
		var ln := maxf(float(r["cum"][k + 1]) - float(r["cum"][k]), 1e-6)
		var first := k == 0
		var lastk := k == P.size() - 2
		var free0 := int(r["ends"][0]) == END_FREE
		var free1 := int(r["ends"][1]) == END_FREE
		var sa := [float(r["S"][0][k]), float(r["S"][1][k])]
		var sb := [float(r["S"][0][k + 1]), float(r["S"][1][k + 1])]
		var ca := [float(r["C"][0][k]), float(r["C"][1][k])]
		var cb := [float(r["C"][0][k + 1]), float(r["C"][1][k + 1])]
		var lake_near := _lakes != null and not _lakes.is_empty() and _lakes.near_box(box)
		var i0 := clampi(ceili((box.position.x - ox) / _res), 0, _n - 1)
		var i1 := clampi(floori((box.end.x - ox) / _res), 0, _n - 1)
		var j0 := clampi(ceili((box.position.y - oz) / _res), 0, _n - 1)
		var j1 := clampi(floori((box.end.y - oz) / _res), 0, _n - 1)
		for j in range(j0, j1 + 1):
			var pz := oz + j * _res
			for i in range(i0, i1 + 1):
				var px := ox + i * _res
				var apx := px - a.x
				var apz := pz - a.y
				if not first and apx * ta.x + apz * ta.y < 0.0:
					continue
				if not lastk and (px - b.x) * tb.x + (pz - b.y) * tb.y >= 0.0:
					continue
				var al := apx * d.x + apz * d.y
				var e := apz * d.x - apx * d.y
				var du := absf(e) - rw
				if first and al < 0.0:
					if free0:
						du = maxf(du, -al)
					elif -al > reach:
						continue
				if lastk and al > ln:
					if free1:
						du = maxf(du, al - ln)
					elif al - ln > reach:
						continue
				var t := clampf(al / ln, 0.0, 1.0)
				var side := 0 if e >= 0.0 else 1
				var s := lerpf(sa[side], sb[side], t)
				if du >= s + REACH:
					continue
				if lake_near and _vis_lake(px, pz):
					continue
				var w := lerpf(W[k], W[k + 1], t)
				var c := lerpf(ca[side], cb[side], t)
				var q := j * _n + i
				if mark[q] == 0:
					mark[q] = 1
					list.append(q)
				if du < 0.0:
					forced[q] = minf(forced[q], w - bed)
					cww[q] = minf(cww[q], w - WATER_CEIL)
					zone[q] = Z_WATER
				elif du <= s:
					forced[q] = minf(forced[q], c - GROUND_DROP)
					cwd[q] = minf(cwd[q], c - GROUND_DROP)
					var zn := Z_COPING if du <= cope else (Z_GRAVEL if side == tow and du <= grav else Z_GRASS)
					zone[q] = maxi(zone[q], zn)
				else:
					var ex := du - s
					lo[q] = maxf(lo[q], c - GROUND_DROP - KF * ex)
					up[q] = minf(up[q], c - GROUND_DROP + KC * ex)
	var g := _tile_g(ij)
	var h := PackedFloat32Array()
	h.resize(nn)
	var cw := PackedFloat32Array()
	cw.resize(nn)
	cw.fill(INF)
	var oi := ij.x * (_n - 1)
	var oj := ij.y * (_n - 1)
	for q in list:
		var gv := g[q]
		var z := zone[q]
		var i := q % _n
		var j := q / _n
		var pinned := z != Z_WATER and _ct(oi + i, oj + j) < gv + PIN
		var v := gv
		if pinned:
			v = gv
		elif forced[q] < INF:
			v = forced[q]
		elif lo[q] > -INF:
			v = up[q] if lo[q] > up[q] else clampf(gv, lo[q], up[q])
		if z == Z_NONE and absf(v - gv) > 0.01:
			z = Z_ENV
			zone[q] = z
		h[q] = v
		if z == Z_WATER:
			cw[q] = cww[q]
		elif not pinned and cwd[q] < INF and not _near_pinned(oi + i, oj + j):
			cw[q] = cwd[q]
	return {"list": list, "h": h, "zone": zone, "cw": cw}

func _near_pinned(gx: int, gz: int) -> bool:
	for dj in range(-GUARD, GUARD + 1):
		for di in range(-GUARD, GUARD + 1):
			var g := _gt(gx + di, gz + dj)
			if not is_nan(g) and _ct(gx + di, gz + dj) < g + PIN:
				return true
	return false

## Ceiling of a texel of another tile (INF where none was stamped).
func _cw_at(cws: Dictionary, gx: int, gz: int) -> float:
	var per := _n - 1
	var best := INF
	# a texel on a tile edge belongs to both tiles: either gives the same value
	for ij in [Vector2i(floori(float(gx) / per), floori(float(gz) / per)), Vector2i(floori(float(gx - 1) / per), floori(float(gz) / per)),
			Vector2i(floori(float(gx) / per), floori(float(gz - 1) / per)), Vector2i(floori(float(gx - 1) / per), floori(float(gz - 1) / per))]:
		if not cws.has(ij):
			continue
		var i: int = gx - ij.x * per
		var j: int = gz - ij.y * per
		if i >= 0 and j >= 0 and i < _n and j < _n:
			best = minf(best, (cws[ij] as PackedFloat32Array)[j * _n + i])
	return best

## Is a texel of another tile water (stamped Z_WATER)?
func _wet_at(zns: Dictionary, gx: int, gz: int) -> bool:
	var per := _n - 1
	for ij in [Vector2i(floori(float(gx) / per), floori(float(gz) / per)), Vector2i(floori(float(gx - 1) / per), floori(float(gz) / per)),
			Vector2i(floori(float(gx) / per), floori(float(gz - 1) / per)), Vector2i(floori(float(gx - 1) / per), floori(float(gz - 1) / per))]:
		if not zns.has(ij):
			continue
		var i: int = gx - ij.x * per
		var j: int = gz - ij.y * per
		if i >= 0 and j >= 0 and i < _n and j < _n and (zns[ij] as PackedByteArray)[j * _n + i] == Z_WATER:
			return true
	return false

## 5.10 The base heights (16 m): the same profile at each base texel near a run (water at W - 0.15, so the far trench
## stays shallow and the ribbon shows), then base_h and base_h_img are made again.
func stamp_base(world) -> void:
	var bh: PackedFloat32Array = world.base_h
	var nx: int = world.base_nx
	var nz: int = world.base_nz
	var res: float = world.base_res
	var bc := PackedFloat32Array()
	if world.base_c_img != null:
		bc = (world.base_c_img as Image).get_data().to_float32_array()
	var done := {}
	var changed := 0
	for ri in runs.size():
		var r: Dictionary = runs[ri]
		for k in (r["P"] as PackedVector2Array).size() - 1:
			var box := _seg_box(r, k)
			for j in range(maxi(0, ceili((box.position.y - world.origin_z) / res)), mini(nz - 1, floori((box.end.y - world.origin_z) / res)) + 1):
				for i in range(maxi(0, ceili((box.position.x - world.origin_x) / res)), mini(nx - 1, floori((box.end.x - world.origin_x) / res)) + 1):
					var q := j * nx + i
					if done.has(q):
						continue
					done[q] = true
					var x: float = world.origin_x + i * res
					var z: float = world.origin_z + j * res
					var v := _base_value(Vector2(x, z), bh[q], bc[q] if bc.size() == bh.size() else INF)
					if absf(v - bh[q]) > 0.001:
						bh[q] = v
						changed += 1
	world.base_h = bh
	world.base_h_img = Image.create_from_data(nx, nz, false, Image.FORMAT_RF, bh.to_byte_array())
	stats["base"] = changed

func _base_value(p: Vector2, gv: float, rv: float) -> float:
	var lst = _grid.get(Vector2i(floori(p.x / CELL), floori(p.y / CELL)))
	if lst == null or _vis_lake(p.x, p.y):
		return gv
	var forced := INF
	var lo := -INF
	var up := INF
	var water := false
	for code: int in lst:
		var ri := code >> 16
		var k := code & 0xffff
		var m := measure(ri, k, p)
		if m.is_empty():
			continue
		var r: Dictionary = runs[ri]
		var du: float = m[0]
		var side: int = m[1]
		var t: float = m[2]
		var s := lerpf(r["S"][side][k], r["S"][side][k + 1], t)
		var w := lerpf(r["W"][k], r["W"][k + 1], t)
		var c := lerpf(r["C"][side][k], r["C"][side][k + 1], t)
		if du < 0.0:
			forced = minf(forced, w - 0.15)
			water = true
		elif du <= s:
			forced = minf(forced, c - GROUND_DROP)
		elif du < s + REACH:
			lo = maxf(lo, c - GROUND_DROP - KF * (du - s))
			up = minf(up, c - GROUND_DROP + KC * (du - s))
	if not water and rv < gv + PIN:
		return gv
	if forced < INF:
		return forced
	if lo > -INF:
		return up if lo > up else clampf(gv, lo, up)
	return gv

## Free the original tiles read for planning and stamping.
func release() -> void:
	_g.clear()
	_c.clear()

# ------------------------------------------------------------------------------------------------ after load
func has_tile(ij: Vector2i) -> bool:
	return tiles.has(ij)

## A tile's heights as read from its file, with the banks' edits (WorldData.load_tile_heights).
func apply_heights(ij: Vector2i, h: PackedFloat32Array) -> PackedFloat32Array:
	var rec = tiles.get(ij)
	if rec == null or h.size() != _n * _n:
		return h
	var idx: PackedInt32Array = rec["idx"]
	var hn: PackedFloat32Array = rec["h"]
	for i in idx.size():
		h[idx[i]] = hn[i]
	return h

## 5.8 The road ceiling with the water and deck ceiling merged (a tile with no road ceiling gets one), for terrain.gd.
func merge_ceiling(ij: Vector2i, cd: PackedFloat32Array) -> PackedFloat32Array:
	var rec = tiles.get(ij)
	if rec == null:
		return cd
	if cd.size() != _n * _n:
		cd = PackedFloat32Array()
		cd.resize(_n * _n)
		cd.fill(1.0e6)
	var idx: PackedInt32Array = rec["idx"]
	var cw: PackedFloat32Array = rec["cw"]
	for i in idx.size():
		if cw[i] < cd[idx[i]]:
			cd[idx[i]] = cw[i]
	return cd

## 5.9 Land cover under the banks: a mud bed with no rock or forest; nothing but grass (gravel on the towpath) under the
## strips, so the canopy raise never lifts ground into one; no slope rock on the envelope's banks.
func patch_weights(ij: Vector2i, wa: Image, wb: Image) -> void:
	var rec = tiles.get(ij)
	if rec == null or wa.get_width() != _n or wb.get_width() != _n or wa.get_height() != _n or wb.get_height() != _n:
		return
	if wa.get_format() != Image.FORMAT_RGBA8:
		wa.convert(Image.FORMAT_RGBA8)
	if wb.get_format() != Image.FORMAT_RGBA8:
		wb.convert(Image.FORMAT_RGBA8)
	var da := wa.get_data()
	var db := wb.get_data()
	var idx: PackedInt32Array = rec["idx"]
	var zs: PackedByteArray = rec["zone"]
	for i in idx.size():
		var o := idx[i] * 4
		match zs[i]:
			Z_WATER:
				db[o + 3] = 255
				da[o] = 0
				da[o + 2] = 0
			Z_COPING, Z_GRAVEL, Z_GRASS:
				da[o] = 0
				da[o + 1] = 0
				da[o + 2] = 0
				da[o + 3] = 0
				if zs[i] == Z_GRAVEL:
					db[o + 1] = 255
			Z_ENV:
				da[o + 2] = mini(da[o + 2], 38)
	wa.set_data(_n, _n, false, Image.FORMAT_RGBA8, da)
	wb.set_data(_n, _n, false, Image.FORMAT_RGBA8, db)

## Dense height change of a tile (edited - original), n x n (scatter re-grounds instances by it). The dry heights: past
## a strip's edge an instance stands on the apron that covers the water ceiling's dip, not in the dip.
func delta_grid(ij: Vector2i) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(_n * _n)
	var rec = tiles.get(ij)
	if rec == null:
		return d
	var idx: PackedInt32Array = rec["idx"]
	var hd: PackedFloat32Array = rec["hd"]
	var ho: PackedFloat32Array = rec["h_old"]
	for i in idx.size():
		d[idx[i]] = hd[i] - ho[i]
	return d

## A tile's baked heights (load_tile_heights) as they would be without the water's ceiling: a texel within one of the
## water drops to the water ceiling (so no terrain triangle rises through the water by a wall), and with 2 m texels the
## triangles on from it dip up to ~2.8 m past it; where a strip ends inside that (a strip narrowed by a road, or one
## raised well above the water) the dip shows past the strip as a ditch. bank_mesh's aprons follow these heights over it.
func dry_heights(ij: Vector2i, h: PackedFloat32Array) -> PackedFloat32Array:
	var rec = tiles.get(ij)
	if rec == null or h.size() != _n * _n:
		return h
	var out := h.duplicate()
	var idx: PackedInt32Array = rec["idx"]
	var hd: PackedFloat32Array = rec["hd"]
	for i in idx.size():
		out[idx[i]] = hd[i]
	return out

func tile_n() -> int:
	return _n

func tile_res() -> float:
	return _res

func log_line() -> String:
	var lv: Array = []
	for L in stats.get("lifted", []):
		lv.append("%.2f" % L)
	var why: Array = []
	for pd in pounds:
		if not bool(pd["lifted"]) and float(pd["length"]) >= POUND_MIN:
			why.append("%s %.0f m: %s" % [str(pd["src"]), float(pd["length"]), str(pd.get("why", ""))])
	return "BANKS: runs %d (canal %.2f km; rivers and streams not walled yet), pounds %d lifted (L=%s)%s, lake-skipped %d m, short %d, ends free %d open %d, wall breaks %d, plan %.0f ms, stamp %.0f ms, tiles %d, texels %d (envelope %d), base texels %d" % [
		int(stats.get("runs", 0)), float(stats.get("km", 0.0)), int(stats.get("pounds", 0)), ",".join(lv),
		("; not lifted: " + "; ".join(why)) if not why.is_empty() else "",
		int(stats.get("lake_skip", 0.0)), int(stats.get("short", 0)), int(stats["ends"][0]), int(stats["ends"][1]),
		int(stats.get("breaks", 0)), float(stats.get("plan_ms", 0.0)), float(stats.get("stamp_ms", 0.0)),
		int(stats.get("tiles", 0)), int(stats.get("texels", 0)), int(stats.get("env", 0)), int(stats.get("base", 0))]

# ------------------------------------------------------------------------------------------- original tiles
func _tile_g(ij: Vector2i) -> PackedFloat32Array:
	if not _g.has(ij):
		var h := PackedFloat32Array()
		if _hi.has(ij):
			h = _read_zf32(_dir.path_join("tiles").path_join("t_%d_%d.zf32" % [ij.x, ij.y]))
			if h.size() != _n * _n:
				h = PackedFloat32Array()
		_g[ij] = h
	return _g[ij]

func _tile_c(ij: Vector2i) -> PackedFloat32Array:
	if not _c.has(ij):
		var h := PackedFloat32Array()
		var path := _dir.path_join("tiles").path_join("t_%d_%d_c.zf32" % [ij.x, ij.y])
		if _hi.has(ij) and FileAccess.file_exists(path):
			h = _read_zf32(path)
			if h.size() != _n * _n:
				h = PackedFloat32Array()
		_c[ij] = h
	return _c[ij]

## Original ground at global texel (gx, gz) (NAN off the tiles).
func _gt(gx: int, gz: int) -> float:
	var per := _n - 1
	var ij := Vector2i(floori(float(gx) / per), floori(float(gz) / per))
	var g := _tile_g(ij)
	if g.is_empty():
		return NAN
	return g[(gz - ij.y * per) * _n + (gx - ij.x * per)]

## Road ceiling at global texel (gx, gz) (INF where none).
func _ct(gx: int, gz: int) -> float:
	var per := _n - 1
	var ij := Vector2i(floori(float(gx) / per), floori(float(gz) / per))
	var c := _tile_c(ij)
	if c.is_empty():
		return INF
	return c[(gz - ij.y * per) * _n + (gx - ij.x * per)]

func _ground(x: float, z: float) -> float:
	return _gt(roundi(x / _res), roundi(z / _res))

func _pinned(x: float, z: float) -> bool:
	var gx := roundi(x / _res)
	var gz := roundi(z / _res)
	var g := _gt(gx, gz)
	return not is_nan(g) and _ct(gx, gz) < g + PIN

static func _read_zf32(path: String) -> PackedFloat32Array:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 4:
		return PackedFloat32Array()
	return bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_DEFLATE).to_float32_array()
