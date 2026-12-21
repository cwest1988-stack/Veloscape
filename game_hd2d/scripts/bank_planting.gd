extends RefCounted
## V-014 planting along the natural banks (Chris, 20 Dec 2026: "keep the sides natural, maybe add bushes and fences at
## the edges, and only add sides when they go under the road"). Rivers and streams keep their old ribbon in the builder's
## channel away from the roads (water_banks.gd "natural"); along both banks of those stretches:
##   bushes: clumps of the builder's bush (smaller, and some gorse, on the moor), set back BUSH_IN..BUSH_OUT from the drawn water's edge,
##     more and taller by rivers, fewer by streams, few in woods, villages and parks, none in a town's middle;
##   fences: the builder's post-and-wire stock fence (hd_wire.gd draws it), now and then post-and-rail, FENCE_IN..FENCE_OUT
##     out along pasture and field banks, in stretches of tens of metres with gaps, stopping short of roads, side roads,
##     gateways, buildings, other water, the lined banks and any wall, hedge or fence already there.
## Only where the water can be seen (VIS_DROP: the ground at its line below the ribbon over most of a slot or block; the
## builder's channel leaves many streams' ribbons under the ground), and no bushes in a roadside crop field (wheat, rape:
## they stood half sunk in the crop; fences only there). Bushes stand back by their crown, not over the water or coping.
## Everything is seeded by the stretch and its place along it, so each tile makes the same planting whatever loads first
## (the ground past the tile's edge read from the tile there).
## The rows go into the tile's own instance buffers as Scatter._read_tile reads it (a worker thread), so they are drawn,
## culled and moved with the rest of the builder's scenery. Off with --no-bank-planting, and with --no-banks.

const PAD := 0.6                 # water_map.gd PAD: the drawn ribbon's edge is width / 2 + this from the line
const BUSH_IN := 0.5             # bushes stand this far past the water's edge ...
const BUSH_OUT := 2.5            # ... to this
const FENCE_IN := 2.65           # fences this far ...
const FENCE_OUT := 3.85          # ... to this (slow noise along the bank)
const FENCE_PIECE := 3.0         # m: one fence piece (the builder's are up to 3.5 m)
const FENCE_BLOCK := 15.0        # m: fence or gap is chosen per block of the bank ...
const FENCE_ON := 0.62           # ... this share fenced
const FIELD := 180.0             # m: per stretch of this, a bank is fenced at all with chance FIELD_ON
const FIELD_ON := 0.75
const RAIL_SHARE := 0.2          # share of fenced blocks that are post-and-rail (the rest post-and-wire)
const MIN_FENCE := 3             # pieces: a shorter fence is left out
const FENCE_CLEAR := 1.6         # m: no fence nearer any water's edge than this
const MOOR_GORSE := 0.4         # share of the moor's bank scrub that is gorse (the rest the builder's bush, smaller)
const SLOT := {"river": 9.0, "stream": 14.0}        # m of bank per bush slot ...
const CLUMP_P := {"river": 0.65, "stream": 0.5}     # ... chance it has a clump ...
const CLUMP_N := {"river": [2, 3], "stream": [1, 3]} # ... of this many bushes ...
const BUSH_S := {"river": [1.4, 3.0], "stream": [0.9, 2.1]}   # ... this tall (m)
const ROAD_M := 3.0              # m past the road's half width kept clear (WorldData.on_road's widest)
const ARM_CELL := 64.0
const OB_CELL := 16.0
const FLOAT_MAX := 1.5           # the water more than this above the ground there: a ribbon in the air, nothing planted
const TOWN_NONE := 8             # houses within ~48 m: none planted ...
const TOWN_THIN := 2             # ... this many: bushes thinned, no fences
const HOUSE_DEFAULT := Rect2(-6.0, -6.0, 12.0, 12.0)   # a house type with no drawn rect (tests: no MeshLib)
const WATER_BLANK := 0.6         # Scatter.WATER_BLANK: house_wall boxes with this alpha are paving slabs (drives, paths)
const LINES := ["wall", "hedge", "hedge_low", "wire_fence", "fence_rail", "garden_wall"]
const POINTS := {"garden_pier": 0.5, "gatepost": 0.5, "gatepost_wood": 0.5, "field_gate": 2.0, "stile": 1.0}
const OVER := ["house_roof", "house_roof_hip", "chimney"]
const VIS_DROP := 0.1            # m: the ground at the line at least this below the ribbon: the water shows there
const VIS_N := 5                 # samples along a bush slot or fence block; VIS_MIN of them must show the water
const VIS_MIN := 4
const CROWN := 0.4               # a bush's crown reaches this x its height x its wider scale from the trunk
const CROP_AT := 2.0             # m past the water's edge: a bush slot there in a crop field has none

const WaterMap := preload("res://scripts/water_map.gd")
const WaterBanks := preload("res://scripts/water_banks.gd")

## What plant needs, made once a world (Scatter.setup), read-only after: the natural river and stream stretches as drawn,
## which tiles each reaches, the side roads' outlines by cell. rects: Scatter.water_context's house rects ({}: a default).
## {} when off (--no-bank-planting, --no-banks, a journey section, no natural water).
static func context(world: WorldData, rects := {}) -> Dictionary:
	var args := OS.get_cmdline_user_args()
	if "--no-bank-planting" in args or "--no-banks" in args or not world.j_owner.is_empty():
		return {}
	var rivers: Array = []
	if not world.water_data.is_empty():
		rivers = world.water_data.get("rivers", [])
	else:
		var path := world.dir.path_join("water.json")
		var raw = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
		if typeof(raw) == TYPE_DICTIONARY:
			rivers = raw.get("rivers", [])
	var ts := world.tile_size
	var hg := crop_script()
	var crops := {}               # (road metre / 10, side) -> crop field there (_crop_at)
	var cgrid: Dictionary = hg._crop_grid(world) if hg != null else {}     # (its cells within reach of the road)
	var cc: float = float(hg.CROP_CELL) if hg != null else 32.0
	var pieces: Array = []
	var tiles := {}
	var km := {"river": 0.0, "stream": 0.0}
	for e in rivers:
		var kind := str(e.get("kind", ""))
		if kind != "river" and kind != "stream":
			continue
		if e.has("run") or str(e.get("why", "")) in ["lake", "floating", "steep"]:
			continue
		var pts: Array = e.get("pts", [])
		if pts.size() < 2:
			continue
		var P := PackedVector2Array()
		var Lv := PackedFloat32Array()
		for q in pts:
			var v := Vector2(float(q[0]), float(q[1]))
			if not P.is_empty() and v.distance_to(P[P.size() - 1]) < 0.05:
				continue
			P.append(v)
			Lv.append(float(q[2]) if (q as Array).size() > 2 else NAN)
		var n := P.size()
		if n < 2:
			continue
		var cum := PackedFloat32Array([0.0])
		for k in range(1, n):
			cum.append(cum[k - 1] + P[k].distance_to(P[k - 1]))
		# vertex normals: the mean of the segments' either side (left of the line's direction)
		var N := PackedVector2Array()
		for k in n:
			var d := Vector2.ZERO
			if k > 0:
				d += (P[k] - P[k - 1]).normalized()
			if k < n - 1:
				d += (P[k + 1] - P[k]).normalized()
			if d.length() < 1e-4:
				d = (P[mini(k + 1, n - 1)] - P[maxi(k - 1, 0)]).normalized()
			d = d.normalized()
			N.append(Vector2(-d.y, d.x))
		var hw := float(e.get("width", 10.0 if kind == "river" else 2.5)) * 0.5 + PAD
		var id := _h(int(e.get("src", 0)), roundi(P[0].x * 10.0), roundi(P[0].y * 10.0))
		var pi := pieces.size()
		var pc := {"kind": kind, "hw": hw, "P": P, "L": Lv, "cum": cum, "N": N, "id": id}
		# the bush slots in a roadside crop field (hd_grass.gd: arable parcels, rural, no pavement; read here, on the main
		# thread, as its look-ups fill caches): slot i side sd at 2 i + (sd > 0)
		var slot: float = SLOT[kind]
		var crop := PackedByteArray()
		crop.resize((floori(cum[n - 1] / slot) + 1) * 2)
		var near_road := false
		for v in P:
			for o in [Vector2.ZERO, Vector2(cc, 0.0), Vector2(-cc, 0.0), Vector2(0.0, cc), Vector2(0.0, -cc)]:
				near_road = near_road or cgrid.has(Vector2i(floori((v.x + o.x) / cc), floori((v.y + o.y) / cc)))
			if near_road:
				break
		for i in (crop.size() / 2 if near_road else 0):
			var f := _frame(pc, minf((float(i) + 0.5) * slot, cum[n - 1]))
			for sd in [-1.0, 1.0]:
				var q: Vector2 = f[0] + (f[1] as Vector2) * sd * (hw + CROP_AT)
				if _crop_at(world, q, hg, crops):
					crop[i * 2 + (1 if sd > 0.0 else 0)] = 1
		pc["crop"] = crop
		pieces.append(pc)
		km[kind] += cum[n - 1] / 1000.0
		var reach := hw + FENCE_OUT + 2.0
		for k in n - 1:
			var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1]).grow(reach)
			for tj in range(floori(box.position.y / ts), floori(box.end.y / ts) + 1):
				for ti in range(floori(box.position.x / ts), floori(box.end.x / ts) + 1):
					var ij := Vector2i(ti, tj)
					if not world.tile_exists(ij):
						continue
					var lst: PackedInt32Array = tiles.get(ij, PackedInt32Array())
					if lst.is_empty() or lst[lst.size() - 1] != pi:
						lst.append(pi)
						tiles[ij] = lst
	if pieces.is_empty():
		return {}
	var agrid := {}
	var polys: Array = world._arm_polys
	for i in polys.size():
		var r: Rect2 = (polys[i]["rect"] as Rect2).grow(2.5)
		for cz in range(floori(r.position.y / ARM_CELL), floori(r.end.y / ARM_CELL) + 1):
			for cx in range(floori(r.position.x / ARM_CELL), floori(r.end.x / ARM_CELL) + 1):
				var c := Vector2i(cx, cz)
				var al: PackedInt32Array = agrid.get(c, PackedInt32Array())
				al.append(i)
				agrid[c] = al
	world.on_road(0.0, 0.0)       # (the road grid, before the worker threads read it)
	return {"world": world, "map": world.water_map(), "banks": world.banks, "pieces": pieces, "tiles": tiles, "agrid": agrid,
		"rects": rects, "tile": ts, "km": km}

## hd_grass.gd, which grows the crops (null in a headless run: it needs the Settings autoload; no crop fields then).
static func crop_script() -> GDScript:
	var ml := Engine.get_main_loop()
	if ml is SceneTree and (ml as SceneTree).root.has_node("Settings"):
		return load("res://scripts/hd_grass.gd")
	return null

## Is q in a roadside crop field (wheat, rape, sunflowers, Christmas trees: hd_grass.gd in_crop_field, without its field
## edge, which reads the tiles' scenery: the parcel's whole reach, CROP_MAX_END past the road's edge)? hg: crop_script().
## (cache: per 10 m of road and side, as hd_grass.gd marks the fields)
static func _crop_at(world: WorldData, q: Vector2, hg: GDScript, cache := {}) -> bool:
	if hg == null:
		return false
	var nr: Dictionary = hg.nearest_road_edge(world, q.x, q.y)
	if not bool(nr["ok"]) or float(nr["off"]) < 1.5 or float(nr["off"]) > float(hg.CROP_MAX_END):
		return false
	var s: float = nr["s"]
	var sd: float = nr["sd"]
	var key := Vector2i(roundi(s / 10.0), 1 if sd > 0.0 else -1)
	if cache.has(key):
		return cache[key]
	var got := false
	if world.zone_at(s, sd) == WorldData.ZONE_RURAL and not world.pavement_at(s, sd):
		var crop: int = hg.field_variant(s, sd, world)
		got = crop == 0 or crop == 1 or crop == 2 or crop == 5
	cache[key] = got
	return got

## Does the water show along piece pc from s0 to s1: the ground at its line VIS_DROP below its ribbon at VIS_MIN of VIS_N
## points? (A level-less line: yes.)
static func _shows(st: Dictionary, pc: Dictionary, s0: float, s1: float) -> bool:
	var got := 0
	for i in VIS_N:
		var f := _frame(pc, lerpf(s0, s1, (float(i) + 0.5) / float(VIS_N)))
		var lv: float = f[2]
		if is_nan(lv) or lv - _ground(st, f[0]) >= VIS_DROP:
			got += 1
	return got >= VIS_MIN

## Worker thread: the planting for tile ij (corner org) added to the tile's instance list `read` ([[name, per-cell counts
## (4), whole buffer, stride], ...], as Scatter._read_tile reads it; its builder scenery is what the fences stop at).
## Returns type -> count added, with "fence_m" and "us".
static func plant(ctx: Dictionary, ij: Vector2i, org: Vector2, read: Array) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var add := place(ctx, ij, org, read)
	var got := {}
	for tname in add:
		if tname == "fence_m":
			got[tname] = add[tname]
			continue
		var cells: Array = add[tname]
		var cnt := 0
		for k in 4:
			cnt += (cells[k] as PackedFloat32Array).size() / 16
		if cnt > 0:
			_merge(read, tname, cells)
			got[tname] = cnt
	got["us"] = Time.get_ticks_usec() - t0
	return got

## The planting for tile ij: type -> [4 per-cell row buffers (tile-local, 16 floats a row)], and "fence_m". Reads only.
static func place(ctx: Dictionary, ij: Vector2i, org: Vector2, read: Array) -> Dictionary:
	var lst = ctx.get("tiles", {}).get(ij)
	if lst == null:
		return {}
	var world: WorldData = ctx["world"]
	var ts := float(ctx["tile"])
	var hn: int = world.hi_n
	var hres: float = world.hi_res
	var h := WorldData.read_zf32(world.tile_path(ij, ".zf32"))
	if h.size() != hn * hn:
		return {}
	if ctx["banks"] != null:
		h = (ctx["banks"] as WaterBanks).apply_heights(ij, h)
	var land := [_png(world.tile_path(ij, "_a.png")), _png(world.tile_path(ij, "_b.png"))]
	var ob := _obstacles(read, org, ctx["rects"], ts)
	var st := {"ctx": ctx, "world": world, "map": ctx["map"], "banks": ctx["banks"], "org": org, "ts": ts, "h": h, "hn": hn,
		"hres": hres, "land": land, "ob": ob, "agrid": ctx["agrid"], "rng": RandomNumberGenerator.new(),
		"out": {"bush": _cells(), "gorse": _cells(), "wire_fence": _cells(), "fence_rail": _cells(), "fence_post": _cells()},
		"fence_m": 0.0, "ij": ij, "nb": {}}
	var rect := Rect2(org, Vector2(ts, ts))
	for pi: int in lst:
		var pc: Dictionary = ctx["pieces"][pi]
		for sd in [-1.0, 1.0]:
			_bushes(st, pc, sd, rect)
			_fences(st, pc, sd, rect)
	var out: Dictionary = st["out"]
	out["fence_m"] = st["fence_m"]
	return out

# ------------------------------------------------------------------------------------------------------------ bushes
static func _bushes(st: Dictionary, pc: Dictionary, sd: float, rect: Rect2) -> void:
	var kind: String = pc["kind"]
	var cum: PackedFloat32Array = pc["cum"]
	var total := cum[cum.size() - 1]
	var slot: float = SLOT[kind]
	var hw: float = pc["hw"]
	var rng: RandomNumberGenerator = st["rng"]
	var s_lo := 0.0
	var s_hi := total
	var span := _span(pc, rect.grow(hw + BUSH_OUT + 6.0))
	if span.x > span.y:
		return
	s_lo = span.x
	s_hi = span.y
	for i in range(maxi(floori(s_lo / slot) - 1, 0), floori(s_hi / slot) + 1):
		rng.seed = _h(int(pc["id"]), i * 2 + (1 if sd > 0.0 else 0), 811)
		var sc := (float(i) + rng.randf_range(0.15, 0.85)) * slot
		if sc > total:
			continue
		var f := _frame(pc, sc)
		var p: Vector2 = f[0]
		var nv: Vector2 = f[1] * sd
		var hab := _habitat(st, p + nv * (hw + 6.0))
		var p_clump := float(CLUMP_P[kind]) * float(hab["bush"])
		if rng.randf() >= p_clump:
			continue
		var crop: PackedByteArray = pc["crop"]
		if i * 2 + 1 < crop.size() and crop[i * 2 + (1 if sd > 0.0 else 0)] == 1:
			continue              # (a crop field: fences only)
		if not _shows(st, pc, float(i) * slot, minf(float(i + 1) * slot, total)):
			continue              # (the water under the ground here: nothing to line)
		var moor: bool = hab["moor"]
		var nb := rng.randi_range(1, 2) if moor else rng.randi_range(int(CLUMP_N[kind][0]), int(CLUMP_N[kind][1]))
		var big := rng.randf_range(float(BUSH_S[kind][0]), float(BUSH_S[kind][1]))
		for b in nb:
			var sb := clampf(sc + rng.randf_range(-2.6, 2.6), 0.0, total)
			var off := hw + rng.randf_range(BUSH_IN, BUSH_OUT) if b > 0 else hw + rng.randf_range(BUSH_IN + 0.4, BUSH_OUT)
			var s := big if b == 0 else big * rng.randf_range(0.55, 0.95)
			var yaw := rng.randf_range(0.0, TAU)
			var sx := rng.randf_range(0.9, 1.4)
			var sz := rng.randf_range(0.9, 1.4)
			var tint := Color(rng.randf_range(0.8, 1.1), rng.randf_range(0.85, 1.1), rng.randf_range(0.75, 1.0), 1.0)
			# (on the moor: scrub, some of it gorse; every draw made before any bush is left out, so a clump across a
			# tile's edge comes out the same from both tiles)
			var gorse := moor and rng.randf() < MOOR_GORSE
			var gw := rng.randf_range(1.0, 1.5)
			var gx := rng.randf_range(0.85, 1.15)
			var gt := Color(rng.randf_range(0.85, 1.1), rng.randf_range(0.85, 1.08), rng.randf_range(0.85, 1.1), 1.0)
			if moor:
				s *= 0.7
			# (set back by its crown, so it does not hang over the water or a walled piece's coping)
			var crown := CROWN * (clampf(s, 0.7, 1.5) * gw * maxf(gx, 1.0) if gorse else s * maxf(sx, sz))
			off += crown
			var fb := _frame(pc, sb)
			var q: Vector2 = fb[0] + fb[1] * sd * off
			if not rect.has_point(q):
				continue
			var lv: float = fb[2]
			if not _bush_ok(st, q, s, q - (fb[1] as Vector2) * sd * crown):
				continue
			var g := _ground(st, q)
			if not is_nan(lv) and lv - g > FLOAT_MAX:
				continue          # (the ribbon in the air here: nothing beside it)
			var lx := q.x - rect.position.x
			var lz := q.y - rect.position.y
			if gorse:
				# gorse (the builder's moor shrub): 0.7-1.5 m, as wide again
				var sy := clampf(s, 0.7, 1.5)
				var sxz := sy * gw
				_row(st, "gorse", lx, lz, yaw, sxz * gx, sy, sxz, g - 0.06 * sy, gt)
			else:
				_row(st, "bush", lx, lz, yaw, s * sx, s, s * sz, g - 0.15 * s, tint)

static func _bush_ok(st: Dictionary, q: Vector2, s: float, inner: Vector2) -> bool:
	var world: WorldData = st["world"]
	if world.on_road(q.x, q.y, ROAD_M):
		return false
	if _on_arm(st, q, 1.0 + 0.3 * s):
		return false
	var map: WaterMap = st["map"]
	if map.in_water(q.x, q.y) or map.edge_distance(q.x, q.y, q.distance_to(inner) + 0.5) < q.distance_to(inner):
		return false              # (in the water, or its crown over it: a bend, another water)
	if st["banks"] != null and ((st["banks"] as WaterBanks).zone_at(q.x, q.y) >= WaterBanks.Z_GRASS or
			(st["banks"] as WaterBanks).zone_at(inner.x, inner.y) >= WaterBanks.Z_GRASS):
		return false
	return not _blocked(st["ob"], q, false)

# ------------------------------------------------------------------------------------------------------------ fences
static func _fences(st: Dictionary, pc: Dictionary, sd: float, rect: Rect2) -> void:
	var cum: PackedFloat32Array = pc["cum"]
	var total := cum[cum.size() - 1]
	if total < FENCE_PIECE * MIN_FENCE:
		return
	var hw: float = pc["hw"]
	var span := _span(pc, rect.grow(hw + FENCE_OUT + 2.0))
	if span.x > span.y:
		return
	var id: int = pc["id"]
	var side := 1 if sd > 0.0 else 0
	var np := ceili(total / FENCE_PIECE)
	# pieces from a little before to a little after the tile's stretch (runs shorter than MIN_FENCE are judged whole)
	var j0 := maxi(floori(span.x / FENCE_PIECE) - 8, 0)
	var j1 := mini(ceili(span.y / FENCE_PIECE) + 8, np)
	var ends: Array = []          # j -> [point, ground] at s = j * FENCE_PIECE (or the end)
	for j in range(j0, j1 + 1):
		var s := minf(float(j) * FENCE_PIECE, total)
		var f := _frame(pc, s)
		var off := hw + _fence_off(id, side, s)
		var p: Vector2 = f[0] + (f[1] as Vector2) * sd * off
		ends.append([p, _ground(st, p), f[2], f[3]])
	var ok := PackedByteArray()
	var rail := PackedByteArray()
	var shows := {}               # block -> the water shows along it
	ok.resize(j1 - j0)
	rail.resize(j1 - j0)
	for j in range(j0, j1):
		var sm := (float(j) + 0.5) * FENCE_PIECE
		if _h01(id, side, floori(sm / FIELD), 31) >= FIELD_ON:
			continue
		var blk := floori(sm / FENCE_BLOCK)
		if _h01(id, side, blk, 32) >= FENCE_ON:
			continue
		if not shows.has(blk):
			shows[blk] = _shows(st, pc, float(blk) * FENCE_BLOCK, minf(float(blk + 1) * FENCE_BLOCK, total))
		if not bool(shows[blk]):
			continue              # (the water under the ground along this block)
		var a: Array = ends[j - j0]
		var b: Array = ends[j - j0 + 1]
		if not _fence_ok(st, pc, sd, a, b):
			continue
		ok[j - j0] = 1
		rail[j - j0] = 1 if _h01(id, side, blk, 33) < RAIL_SHARE else 0
	# runs of MIN_FENCE pieces or more; the pieces whose middle is in the tile
	var rng: RandomNumberGenerator = st["rng"]
	var j := j0
	while j < j1:
		if ok[j - j0] == 0:
			j += 1
			continue
		var r0 := j
		while j < j1 and ok[j - j0] == 1 and rail[j - j0] == rail[r0 - j0]:
			j += 1
		if j - r0 < MIN_FENCE:
			continue
		var is_rail := rail[r0 - j0] == 1
		for k in range(r0, j):
			var a: Array = ends[k - j0]
			var b: Array = ends[k - j0 + 1]
			var pa: Vector2 = a[0]
			var pb: Vector2 = b[0]
			var m := (pa + pb) * 0.5
			if not rect.has_point(m):
				continue
			rng.seed = _h(id, k * 2 + side, 977)
			var ha: float = a[1]
			var hb: float = b[1]
			var d := pb - pa
			var L := d.length()
			var g := rng.randf_range(0.88, 1.08)
			var col := Color(0.45 * g, 0.36 * g, 0.27 * g, 1.0)
			var lm := m - rect.position
			var perp := Vector2(-d.y, d.x) / L * 0.07
			if is_rail:
				# (a rigid section: sunk to the ground under its middle where that dips, never standing over it)
				var foot := minf((ha + hb) * 0.5, _ground(st, m))
				_raw(st, "fence_rail", Vector3(d.x, hb - ha, d.y), Vector3(0.0, 1.1 * rng.randf_range(0.88, 1.12), 0.0),
					Vector3(perp.x, 0.0, perp.y), Vector3(lm.x, foot, lm.y), col)
				for e in ([pa, pb] if k == j - 1 else [pa]):
					var pe: Vector2 = e
					if rect.has_point(pe):
						var lp := pe - rect.position
						_raw(st, "fence_post", Vector3(0.14, 0.0, 0.0), Vector3(0.0, 1.3, 0.0), Vector3(0.0, 0.0, 0.14),
							Vector3(lp.x, (ha if e == pa else hb) - 0.1, lp.y), col)
			else:
				_raw(st, "wire_fence", Vector3(d.x, hb - ha, d.y), Vector3(0.0, 1.15 * rng.randf_range(0.96, 1.04), 0.0),
					Vector3(perp.x, 0.0, perp.y), Vector3(lm.x, (ha + hb) * 0.5 - 0.05, lm.y), col)
			st["fence_m"] = float(st["fence_m"]) + L

## The fence's distance past the water's edge along the bank: slow noise between FENCE_IN and FENCE_OUT.
static func _fence_off(id: int, side: int, s: float) -> float:
	var p1 := _h01(id, side, 0, 41) * TAU
	var p2 := _h01(id, side, 0, 42) * TAU
	var n := 0.6 * sin(s / 23.0 + p1) + 0.4 * sin(s / 9.7 + p2)
	return lerpf(FENCE_IN, FENCE_OUT, 0.5 + 0.5 * n)

## A fence piece from a to b ([point, ground, level, tangent]): on pasture or field, in the open (no village), clear of
## the road, side roads, water, lined banks and what stands there, and lying along the bank (not folded at a bend).
static func _fence_ok(st: Dictionary, pc: Dictionary, sd: float, a: Array, b: Array) -> bool:
	var pa: Vector2 = a[0]
	var pb: Vector2 = b[0]
	var d := pb - pa
	var L := d.length()
	if L < 1.2 or L > FENCE_PIECE * 1.8:
		return false
	var t: Vector2 = a[3]
	if d.dot(t) < 0.5 * L:
		return false                      # (the inside of a tight bend: the offset line folds)
	if absf(float(b[1]) - float(a[1])) > 0.5 * L:
		return false                      # (a cliff or the channel's side)
	var m := (pa + pb) * 0.5
	var nv: Vector2 = Vector2(-t.y, t.x) * sd
	var hab := _habitat(st, m + nv * 3.0)
	if not bool(hab["fence"]):
		return false
	var lv: float = a[2]
	if not is_nan(lv) and lv - minf(float(a[1]), float(b[1])) > FLOAT_MAX:
		return false
	var world: WorldData = st["world"]
	var map: WaterMap = st["map"]
	var banks = st["banks"]
	for i in 4:
		var q := pa.lerp(pb, float(i) / 3.0)
		if world.on_road(q.x, q.y, ROAD_M):
			return false
		if map.in_water(q.x, q.y):
			return false
		# (water of its own: never nearer its edge than FENCE_IN - 0.6, e.g. past a confluence or at a bend)
		var w1 := q + nv * 1.5
		if map.in_water(w1.x, w1.y) or map.in_water(q.x - nv.x * 1.9, q.y - nv.y * 1.9):
			return false
		if banks != null and (banks as WaterBanks).zone_at(q.x, q.y) >= WaterBanks.Z_GRASS:
			return false
		if _on_arm(st, q, 2.5):
			return false
		if _blocked(st["ob"], q, true):
			return false
		if map.edge_distance(q.x, q.y, 3.0) < FENCE_CLEAR:
			return false                  # (another water's edge near: a confluence, a lake's shore)
	return true

# ------------------------------------------------------------------------------------------------------------ helpers
## The stretch [s0, s1] of a piece's line within the box (x > y: none).
static func _span(pc: Dictionary, box: Rect2) -> Vector2:
	var P: PackedVector2Array = pc["P"]
	var cum: PackedFloat32Array = pc["cum"]
	var lo := INF
	var hi := -INF
	for k in P.size() - 1:
		var sb := Rect2(P[k], Vector2.ZERO).expand(P[k + 1])
		if sb.intersects(box, true):
			lo = minf(lo, cum[k])
			hi = maxf(hi, cum[k + 1])
	return Vector2(lo, hi)

## A piece at s along it: [point, normal (left of its direction, smoothed at the vertices), level, tangent].
static func _frame(pc: Dictionary, s: float) -> Array:
	var cum: PackedFloat32Array = pc["cum"]
	var P: PackedVector2Array = pc["P"]
	var N: PackedVector2Array = pc["N"]
	var Lv: PackedFloat32Array = pc["L"]
	var n := cum.size()
	var k := clampi(cum.bsearch(s, true) - 1, 0, n - 2)
	var ln := maxf(cum[k + 1] - cum[k], 1e-6)
	var t := clampf((s - cum[k]) / ln, 0.0, 1.0)
	var nv := N[k].lerp(N[k + 1], t).normalized()
	return [P[k].lerp(P[k + 1], t), nv, lerpf(Lv[k], Lv[k + 1], t), (P[k + 1] - P[k]) / ln]

## The drawn ground at p (the bank edits applied); past the tile's edge from the tile there (read once per call of place).
static func _ground(st: Dictionary, p: Vector2) -> float:
	var org: Vector2 = st["org"]
	var hres: float = st["hres"]
	var ts: float = st["ts"]
	var ij := Vector2i(floori(p.x / ts), floori(p.y / ts))
	if ij == st["ij"]:
		return WorldData._bilinear(st["h"], st["hn"], st["hn"], (p.x - org.x) / hres, (p.y - org.y) / hres)
	var nb: Dictionary = st["nb"]
	if not nb.has(ij):
		var world: WorldData = st["world"]
		var h2 := PackedFloat32Array()
		if world.tile_exists(ij):
			h2 = WorldData.read_zf32(world.tile_path(ij, ".zf32"))
			if h2.size() == int(st["hn"]) * int(st["hn"]) and st["banks"] != null:
				h2 = (st["banks"] as WaterBanks).apply_heights(ij, h2)
		nb[ij] = h2
	var h: PackedFloat32Array = nb[ij]
	if h.size() != int(st["hn"]) * int(st["hn"]):
		return WorldData._bilinear(st["h"], st["hn"], st["hn"], (p.x - org.x) / hres, (p.y - org.y) / hres)
	return WorldData._bilinear(h, st["hn"], st["hn"], (p.x - float(ij.x) * ts) / hres, (p.y - float(ij.y) * ts) / hres)

## What grows at p, from the tile's land-cover weights (builder landcover.weights; A: forest, farmland, rock, heath;
## B: meadow / wetland, built-up / gravel, mown park, water bed) and the houses round it: {bush: clump chance factor,
## moor: small scrub and gorse, fence: fenced}.
static func _habitat(st: Dictionary, p: Vector2) -> Dictionary:
	var houses := _houses_near(st["ob"], p)
	if houses >= TOWN_NONE:
		return {"bush": 0.0, "moor": false, "fence": false}
	var a := _px(st, 0, p)
	var b := _px(st, 1, p)
	var forest := a.r
	var moor := a.b + a.a
	var built := b.g + b.b
	var bush := 1.0
	var fence := true
	var is_moor := false
	if moor > 0.45:
		bush = 0.45
		is_moor = true
		fence = false
	elif forest > 0.45:
		bush = 0.45
		fence = false
	elif built > 0.35:
		bush = 0.3
		fence = false
	elif a.g > 0.5:
		bush = 0.8
	if houses >= TOWN_THIN:
		bush *= 0.35
		fence = false
	return {"bush": bush, "moor": is_moor, "fence": fence}

static func _png(path: String) -> Image:
	if not FileAccess.file_exists(path):
		return null
	var im := Image.load_from_file(path)
	if im == null or im.is_empty():
		return null
	if im.get_format() != Image.FORMAT_RGBA8:
		im.convert(Image.FORMAT_RGBA8)
	return im

static func _px(st: Dictionary, which: int, p: Vector2) -> Color:
	var im = st["land"][which]
	if im == null:
		return Color(0, 0, 0, 0)
	var img: Image = im
	var n := img.get_width()
	var org: Vector2 = st["org"]
	var ts: float = st["ts"]
	var c := clampi(roundi((p.x - org.x) / ts * float(n - 1)), 0, n - 1)
	var r := clampi(roundi((p.y - org.y) / ts * float(img.get_height() - 1)), 0, img.get_height() - 1)
	return img.get_pixel(c, r)

static func _on_arm(st: Dictionary, q: Vector2, r: float) -> bool:
	var lst = (st["agrid"] as Dictionary).get(Vector2i(floori(q.x / ARM_CELL), floori(q.y / ARM_CELL)))
	if lst == null:
		return false
	var polys: Array = (st["world"] as WorldData)._arm_polys
	for o in [Vector2.ZERO, Vector2(r, 0.0), Vector2(-r, 0.0), Vector2(0.0, r), Vector2(0.0, -r)]:
		var p: Vector2 = q + o
		for i: int in lst:
			var a: Dictionary = polys[i]
			if (a["rect"] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, a["poly"]):
				return true
	return false

## The tile's builder scenery that planting keeps clear of, by OB_CELL cell (world x / z): buildings (their drawn rect or
## box), paving slabs, walls, hedges and fences (their line and thickness), gateways, piers and stiles; and the houses per
## 32 m cell (_houses_near).
static func _obstacles(read: Array, org: Vector2, rects: Dictionary, ts: float) -> Dictionary:
	var kind := PackedByteArray()          # 0 building, 1 slab, 2 line, 3 point
	var a := PackedVector2Array()          # centre / line start / point
	var b := PackedVector2Array()          # x axis (unit) / line end
	var c := PackedVector2Array()          # z axis (unit)
	var e := PackedVector2Array()          # half extents / (half thickness, 0) / (radius, 0)
	var grid := {}
	var houses := {}
	for r in read:
		var tname: String = r[0]
		if int(r[3]) != 16:
			continue
		var house := tname.begins_with("house_") and not tname in OVER
		var line := tname in LINES
		var point := POINTS.has(tname)
		if not house and not line and not point:
			continue
		var data: PackedFloat32Array = r[2]
		var n := data.size() / 16
		for i in n:
			var o := i * 16
			var ctr := Vector2(data[o + 3] + org.x, data[o + 11] + org.y)
			var ax := Vector2(data[o], data[o + 8])
			var az := Vector2(data[o + 2], data[o + 10])
			var box: Rect2
			if house:
				var slab := (tname == "house_wall" or tname == "house_wall_flat") and absf(data[o + 15] - WATER_BLANK) < 0.05
				var rr: Rect2
				if tname == "house_wall" or tname == "house_wall_flat":
					rr = Rect2(-0.5 * ax.length(), -0.5 * az.length(), ax.length(), az.length())
				else:
					rr = rects.get(tname, HOUSE_DEFAULT)
				var ux := ax.normalized()
				var uz := az.normalized()
				var cc := ctr + ux * rr.get_center().x + uz * rr.get_center().y
				kind.append(1 if slab else 0)
				a.append(cc)
				b.append(ux)
				c.append(uz)
				e.append(rr.size * 0.5)
				var rad := (rr.size * 0.5).length()
				box = Rect2(cc, Vector2.ZERO).grow(rad)
				if not slab:
					var hc := Vector2i(floori(ctr.x / 32.0), floori(ctr.y / 32.0))
					houses[hc] = int(houses.get(hc, 0)) + 1
			elif line:
				var pa := ctr - ax * 0.5
				var pb := ctr + ax * 0.5
				kind.append(2)
				a.append(pa)
				b.append(pb)
				c.append(Vector2.ZERO)
				e.append(Vector2(az.length() * 0.5, 0.0))
				box = Rect2(pa, Vector2.ZERO).expand(pb).grow(az.length() * 0.5)
			else:
				kind.append(3)
				a.append(ctr)
				b.append(Vector2.ZERO)
				c.append(Vector2.ZERO)
				e.append(Vector2(float(POINTS[tname]), 0.0))
				box = Rect2(ctr, Vector2.ZERO).grow(float(POINTS[tname]))
			box = box.grow(6.0)
			var idx := kind.size() - 1
			for cz in range(floori(box.position.y / OB_CELL), floori(box.end.y / OB_CELL) + 1):
				for cx in range(floori(box.position.x / OB_CELL), floori(box.end.x / OB_CELL) + 1):
					var key := Vector2i(cx, cz)
					var lst: PackedInt32Array = grid.get(key, PackedInt32Array())
					lst.append(idx)
					grid[key] = lst
	return {"kind": kind, "a": a, "b": b, "c": c, "e": e, "grid": grid, "houses": houses}

## Is p too near the tile's scenery for a bush (fence false) or a fence (true)?
static func _blocked(ob: Dictionary, p: Vector2, fence: bool) -> bool:
	var lst = (ob["grid"] as Dictionary).get(Vector2i(floori(p.x / OB_CELL), floori(p.y / OB_CELL)))
	if lst == null:
		return false
	var kind: PackedByteArray = ob["kind"]
	var A: PackedVector2Array = ob["a"]
	var B: PackedVector2Array = ob["b"]
	var C: PackedVector2Array = ob["c"]
	var E: PackedVector2Array = ob["e"]
	for i: int in lst:
		match kind[i]:
			0, 1:
				var g := (5.0 if fence else 3.0) if kind[i] == 0 else (2.0 if fence else 1.0)
				var v := p - A[i]
				if absf(v.dot(B[i])) < E[i].x + g and absf(v.dot(C[i])) < E[i].y + g:
					return true
			2:
				var g := E[i].x + (1.5 if fence else 0.6)
				if p.distance_squared_to(Geometry2D.get_closest_point_to_segment(p, A[i], B[i])) < g * g:
					return true
			_:
				var g := E[i].x + (4.0 if fence else 1.5)
				if p.distance_squared_to(A[i]) < g * g:
					return true
	return false

## Houses within ~48 m of p (the 3 x 3 32 m cells round it).
static func _houses_near(ob: Dictionary, p: Vector2) -> int:
	var hs: Dictionary = ob["houses"]
	if hs.is_empty():
		return 0
	var c := Vector2i(floori(p.x / 32.0), floori(p.y / 32.0))
	var n := 0
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			n += int(hs.get(c + Vector2i(dx, dz), 0))
	return n

static func _cells() -> Array:
	return [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]

static func _cell_of(st: Dictionary, lx: float, lz: float) -> int:
	var half: float = float(st["ts"]) * 0.5
	return (2 if lz >= half else 0) + (1 if lx >= half else 0)

## A yawed, scaled shrub row (the builder's yaw_scale_basis), tile-local.
static func _row(st: Dictionary, tname: String, lx: float, lz: float, yaw: float, sx: float, sy: float, sz: float, y: float, col: Color) -> void:
	var c := cos(yaw)
	var s := sin(yaw)
	_raw(st, tname, Vector3(c * sx, 0.0, -s * sx), Vector3(0.0, sy, 0.0), Vector3(s * sz, 0.0, c * sz), Vector3(lx, y, lz), col)

## One instance row: basis columns X, Y, Z, origin O (tile-local), colour; MultiMesh TRANSFORM_3D row order.
static func _raw(st: Dictionary, tname: String, X: Vector3, Y: Vector3, Z: Vector3, O: Vector3, col: Color) -> void:
	var cells: Array = st["out"][tname]
	var k := _cell_of(st, O.x, O.z)
	var buf: PackedFloat32Array = cells[k]
	buf.append_array(PackedFloat32Array([X.x, Y.x, Z.x, O.x, X.y, Y.y, Z.y, O.y, X.z, Y.z, Z.z, O.z, col.r, col.g, col.b, col.a]))
	cells[k] = buf

## Rows added to a type of the tile's list (cell order kept).
static func _merge(read: Array, tname: String, cells: Array) -> void:
	var ti := -1
	for i in read.size():
		if read[i][0] == tname and int(read[i][3]) == 16:
			ti = i
			break
	if ti < 0:
		read.append([tname, [0, 0, 0, 0], PackedFloat32Array(), 16])
		ti = read.size() - 1
	var counts: Array = read[ti][1]
	var data: PackedFloat32Array = read[ti][2]
	var out := PackedFloat32Array()
	var nc: Array = []
	var start := 0
	for k in 4:
		var n0 := int(counts[k])
		if n0 > 0:
			out.append_array(data.slice(start * 16, (start + n0) * 16))
		start += n0
		var extra: PackedFloat32Array = cells[k]
		out.append_array(extra)
		nc.append(n0 + extra.size() / 16)
	read[ti][1] = nc
	read[ti][2] = out

static func _h(a: int, b: int, c: int) -> int:
	var h := (a * 73856093) ^ (b * 19349663) ^ (c * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return h & 0x7fffffff

static func _h01(a: int, b: int, c: int, salt: int) -> float:
	return float(_h(a ^ (salt * 7919), b, c) & 0xFFFF) / 65535.0
