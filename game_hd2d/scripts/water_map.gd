extends RefCounted
## The water the game draws (water.gd), as one map for "is this in the water?" (V-013; Chris, 19 Dec 2026: "i saw a house
## in the canal on my so route"). WorldData builds one per world from its water.json (water_map()); it never changes
## after, so the scatter's worker threads read it freely. x east, z south, world metres.
##   Rivers, canals and streams: water.gd draws a flat ribbon width / 2 + PAD each side of the line, at each point's
##   surface level. Here each pair of points is a capsule of that half width: a hair wider on the outside of a bend and
##   round past the ends, so on the safe side; (V-018) not past an end at a culvert's headwall by the road (water_banks.gd
##   TIP_HEAD: the water stops at the stone, and the verge behind it keeps its grass).
##   Lakes and the sea: drawn flat at their level inside the outer rings. water.gd draws them over their islands (inner
##   rings) too, so an island is dry only where the ground stands above that level: a query given a height y below it
##   counts the island as water (c2c s02: trees 0.6 m under the lake on one). A lake has one level over its whole
##   outline, and the builder maps river-bank areas as lakes, so on a slope much of one can lie under the ground
##   (climb-horseshoe-pass: bushes 50 m above their "lake").
## Queries given a height y count water only where its surface is no more than ABOVE below y (a bridge, an embankment,
## that hillside), except that the rect / polygon queries always count rivers: they follow the ground, and a house over a
## cutting is as wrong as one in it.
## Queries: in_water, level_at, edge_distance, rect_near / poly_near (buildings and yards, with the bank clearance).

## water.gd draws a river ribbon this far past half its width on each side
const PAD := 0.6
## Clearance kept between a building and the drawn water edge, by kind: the flat strip that V-014's bank walls will have
## behind them (the towpath on a canal, the bank top on a river or stream; 0.5 m round lakes, for channel-like ones). The
## builder keeps the same numbers (builder/veloscape_builder/water_clear.py; its test checks they match).
## (V-014) canal 3.6: its coping, towpath and grass edge (water_banks.gd KINDS sout); river 3.2 and stream 2.9: the
## coping and grass strip of their walls where they go under a road, kept along their natural banks too (the room for
## bank_planting.gd's bushes and fences)
const CLEAR_CANAL := 3.6
const CLEAR_RIVER := 3.2
const CLEAR_STREAM := 2.9
const CLEAR_LAKE := 0.5
const KINDS := ["canal", "river", "stream"]                 # ribbon kind codes 0..2 (anything else counts as a river)
const CLEAR_BY_KIND := [CLEAR_CANAL, CLEAR_RIVER, CLEAR_STREAM]
const CLEAR_MAX := CLEAR_CANAL
## m: something whose base stands more than this above a water surface is not in that water
const ABOVE := 2.0
const CELL := 32.0

var seg_a := PackedVector2Array()       # river segments: ends,
var seg_b := PackedVector2Array()
var seg_ya := PackedFloat32Array()      # ... surface level at each end,
var seg_yb := PackedFloat32Array()
var seg_hw := PackedFloat32Array()      # ... drawn half width,
var seg_kind := PackedByteArray()       # ... KINDS code
var lakes: Array = []                   # [{level, sea, outer: [PackedVector2Array], inner: [...], box: Rect2, rows, rings}]
var edge_a := PackedVector2Array()      # every lake ring's edges (outer and inner)
var edge_b := PackedVector2Array()
var edge_lake := PackedInt32Array()
var edge_ring := PackedInt32Array()     # ... and which ring of its lake (its outer rings first, then its islands)
var _segs := {}          # Vector2i cell -> PackedInt32Array: segments whose ribbon reaches into the cell
var _edges := {}         # Vector2i cell -> PackedInt32Array: lake edges crossing the cell
var _edge_lakes := {}    # Vector2i cell -> PackedInt32Array: the lakes those edges belong to
var _inside := {}        # Vector2i cell -> PackedInt32Array: lakes the cell lies wholly inside (no edge of theirs in it)
var _island := {}        # Vector2i cell -> PackedInt32Array: lakes the cell lies wholly on an island of (no edge in it)
var _any := {}           # Vector2i cell -> true: any of the above

func is_empty() -> bool:
	return _any.is_empty()

## Read water.json (a missing or broken file leaves the map empty: no water).
func load_file(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) == TYPE_DICTIONARY:
		build(d)

## Build from water.json's contents: {"lakes": [{level, outer, inner, sea?}], "rivers": [{kind, width, pts: [[x, z, y]]}]}.
func build(data: Dictionary) -> void:
	for river in data.get("rivers", []):
		var pts: Array = river.get("pts", [])
		if pts.size() < 2:
			continue
		var hw := float(river.get("width", 4.0)) * 0.5 + PAD
		var kind := KINDS.find(str(river.get("kind", "river")))
		if kind < 0:
			kind = 1
		var tips: Array = river.get("tips", [0, 0])
		for k in pts.size() - 1:
			var p: Array = pts[k]
			var q: Array = pts[k + 1]
			var a := Vector2(float(p[0]), float(p[1]))
			var b := Vector2(float(q[0]), float(q[1]))
			var ln := a.distance_to(b)
			if k == 0 and int(tips[0]) == 2 and ln > 0.2:
				a = a.lerp(b, minf(hw * 0.5, ln - 0.1) / ln)     # (its round end about the headwall's stone)
			if k == pts.size() - 2 and int(tips[1]) == 2 and ln > 0.2:
				b = b.lerp(a, minf(hw * 0.5, a.distance_to(b) - 0.1) / a.distance_to(b))
			var i := seg_a.size()
			seg_a.append(a)
			seg_b.append(b)
			seg_ya.append(float(p[2]) if p.size() > 2 else INF)     # (no level: always counts)
			seg_yb.append(float(q[2]) if q.size() > 2 else INF)
			seg_hw.append(hw)
			seg_kind.append(kind)
			_register(_segs, Rect2(a, Vector2.ZERO).expand(b).grow(hw), i)
	for lake in data.get("lakes", []):
		var rec := {"level": float(lake.get("level", 0.0)), "sea": bool(lake.get("sea", false)), "outer": [], "inner": []}
		var box := Rect2()
		var k := lakes.size()
		for key in ["outer", "inner"]:
			for ring in lake.get(key, []):
				var pts := PackedVector2Array()
				for p in ring:
					pts.append(Vector2(float(p[0]), float(p[1])))
				if pts.size() > 3 and pts[0].distance_to(pts[pts.size() - 1]) < 0.01:
					pts.remove_at(pts.size() - 1)     # (closed rings repeat their first point: as water.gd)
				if pts.size() < 3:
					continue
				(rec[key] as Array).append(pts)
				if key == "outer":
					var rb := Rect2(pts[0], Vector2.ZERO)
					for p in pts:
						rb = rb.expand(p)
					box = rb if (rec["outer"] as Array).size() == 1 else box.merge(rb)
		if (rec["outer"] as Array).is_empty():
			continue
		rec["box"] = box
		lakes.append(rec)
		var cells := {}
		var rows := {}                    # row of cells -> PackedInt32Array: this lake's edges that reach into it
		var ring := 0
		for key in ["outer", "inner"]:
			for pts: PackedVector2Array in rec[key]:
				for e in pts.size():
					var a := pts[e]
					var b := pts[(e + 1) % pts.size()]
					var ei := edge_a.size()
					edge_a.append(a)
					edge_b.append(b)
					edge_lake.append(k)
					edge_ring.append(ring)
					for c in _register(_edges, Rect2(a, Vector2.ZERO).expand(b), ei):
						cells[c] = true
					for r in range(floori(minf(a.y, b.y) / CELL), floori(maxf(a.y, b.y) / CELL) + 1):
						var lst: PackedInt32Array = rows.get(r, PackedInt32Array())
						lst.append(ei)
						rows[r] = lst
				ring += 1
		rec["rows"] = rows
		rec["rings"] = ring
		for c in cells:
			var have: PackedInt32Array = _edge_lakes.get(c, PackedInt32Array())
			have.append(k)
			_edge_lakes[c] = have
		_fill_cells(k, rec, cells)

## The cells of lake k that none of its edges reach (`crossed`), by where their middle lies: in its water (_inside) or
## on one of its islands (_island). A scanline along each row of cell middles (the even-odd crossings of each ring), so
## a lake costs its edges + its cells, not cells x edges (a point-in-polygon test per cell took 1.9 s on the main thread
## as climb-horseshoe-pass loaded: 90,000 cells in one lake's box, 1709 edges).
func _fill_cells(k: int, rec: Dictionary, crossed: Dictionary) -> void:
	var box: Rect2 = rec["box"]
	var c0 := _cell(box.position)
	var c1 := _cell(box.end)
	var nrows := c1.y - c0.y + 1
	var outer: Array = _row_crossings(rec["outer"], c0.y, nrows)
	var inner: Array = _row_crossings(rec["inner"], c0.y, nrows)
	for r in nrows:
		var cz := c0.y + r
		var wet := {}
		for xs: Array in outer:
			var row: PackedFloat64Array = xs[r]
			# cells whose middle lies between a pair of crossings: inside this ring
			for j in range(0, row.size() - 1, 2):
				for cx in range(maxi(ceili(row[j] / CELL - 0.5), c0.x), mini(ceili(row[j + 1] / CELL - 0.5) - 1, c1.x) + 1):
					wet[cx] = true
		for cx: int in wet:
			var c := Vector2i(cx, cz)
			if crossed.has(c):
				continue
			var xm := (cx + 0.5) * CELL
			var isle := false
			for xs: Array in inner:
				if (xs[r] as PackedFloat64Array).bsearch(xm) % 2 == 1:
					isle = true
					break
			var grid: Dictionary = _island if isle else _inside
			var lst: PackedInt32Array = grid.get(c, PackedInt32Array())
			lst.append(k)
			grid[c] = lst
			_any[c] = true

## Per ring, per row of cells from row z0 (nrows of them): the sorted x where the ring's edges cross the row's middle line
## (z = (row + 0.5) * CELL; an edge counts from its lower end, inclusive, to its upper end, exclusive, so a vertex on the
## line is counted once).
static func _row_crossings(rings: Array, z0: int, nrows: int) -> Array:
	var out: Array = []
	for pts: PackedVector2Array in rings:
		var rows: Array = []          # (plain Arrays while filling: a packed array taken out of an Array is a copy)
		rows.resize(nrows)
		for r in nrows:
			rows[r] = []
		var n := pts.size()
		for e in n:
			var a := pts[e]
			var b := pts[(e + 1) % n]
			if a.y == b.y:
				continue
			var lo := minf(a.y, b.y)
			var hi := maxf(a.y, b.y)
			for row in range(maxi(ceili(lo / CELL - 0.5), z0), mini(ceili(hi / CELL - 0.5) - 1, z0 + nrows - 1) + 1):
				var zm := (row + 0.5) * CELL
				(rows[row - z0] as Array).append(a.x + (zm - a.y) * (b.x - a.x) / (b.y - a.y))
		for r in nrows:
			var row := PackedFloat64Array(rows[r])
			row.sort()
			rows[r] = row
		out.append(rows)
	return out

static func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.y / CELL))

## Put item i in every cell the box touches; returns those cells.
func _register(grid: Dictionary, box: Rect2, i: int) -> Array:
	var out: Array = []
	var c0 := _cell(box.position)
	var c1 := _cell(box.end)
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var c := Vector2i(cx, cz)
			var lst: PackedInt32Array = grid.get(c, PackedInt32Array())
			lst.append(i)
			grid[c] = lst
			_any[c] = true
			out.append(c)
	return out

## Inside lake k's water: an outer ring and no inner one (an island), unless what stands on the island stands below the
## lake's level (y; NAN: no height, the island is dry): water.gd draws the lake over it. Even-odd per ring along a ray
## towards +x, in 64-bit floats, over the edges in p's row of cells only (the same rule as the cells' scanline fill).
## Not Geometry2D.is_point_in_polygon: it works in 32-bit floats along a slanted ray and got the side wrong at points
## metres from any edge (19 Dec 2026: a bush 2.9 m outside a lake on a Weardale build, 10 cell middles on
## climb-horseshoe-pass and demo-loop).
func _in_lake(k: int, p: Vector2, y := NAN) -> bool:
	var rec: Dictionary = lakes[k]
	var box: Rect2 = rec["box"]
	if p.x < box.position.x or p.y < box.position.y or p.x > box.end.x or p.y > box.end.y:
		return false
	var lst = (rec["rows"] as Dictionary).get(floori(p.y / CELL))
	if lst == null:
		return false
	var x := float(p.x)
	var z := float(p.y)
	var odd := PackedByteArray()
	odd.resize(int(rec["rings"]))
	for e: int in lst:
		var a := edge_a[e]
		var b := edge_b[e]
		if (a.y > z) != (b.y > z) and float(a.x) + (z - a.y) * (float(b.x) - a.x) / (float(b.y) - a.y) > x:
			odd[edge_ring[e]] ^= 1
	var n_outer := (rec["outer"] as Array).size()
	var wet := false
	for r in n_outer:
		if odd[r] == 1:
			wet = true
			break
	if not wet:
		return false
	for r in range(n_outer, odd.size()):
		if odd[r] == 1:
			return _under(float(rec["level"]), y)
	return true

## Is something standing at y below a lake's surface at `level` (on an island the lake is drawn over)? NAN: no.
static func _under(level: float, y: float) -> bool:
	return not is_nan(y) and y < level

## Does water with this surface count for something standing at y (NAN: no height given, always)?
static func _counts(level: float, y: float) -> bool:
	return is_nan(y) or y < level + ABOVE

## The surface of the drawn water at (x, z) that counts for something standing at y (see _counts), or NAN where there is
## none. Ribbons first (a river crossing a lake: its own level).
func level_at(x: float, z: float, y := NAN) -> float:
	var p := Vector2(x, z)
	var c := _cell(p)
	if not _any.has(c):
		return NAN
	var lv := _ribbon_level(p, c, y)
	if not is_nan(lv):
		return lv
	var inl = _inside.get(c)
	if inl != null:
		for k: int in inl:
			if _counts(float(lakes[k]["level"]), y):
				return float(lakes[k]["level"])
	var isl = _island.get(c)
	if isl != null:
		for k: int in isl:
			if _under(float(lakes[k]["level"]), y):
				return float(lakes[k]["level"])
	var el = _edge_lakes.get(c)
	if el != null:
		for k: int in el:
			if _counts(float(lakes[k]["level"]), y) and _in_lake(k, p, y):
				return float(lakes[k]["level"])
	return NAN

func _ribbon_level(p: Vector2, c: Vector2i, y: float) -> float:
	var segs = _segs.get(c)
	if segs != null:
		for i: int in segs:
			var a := seg_a[i]
			var ab := seg_b[i] - a
			var l2 := ab.length_squared()
			var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0) if l2 > 0.0 else 0.0
			if p.distance_squared_to(a + ab * t) <= seg_hw[i] * seg_hw[i]:
				var lv := lerpf(seg_ya[i], seg_yb[i], t)
				if _counts(lv, y):
					return lv
	return NAN

## Is (x, z) in the drawn water (that counts for something standing at y: see _counts)?
func in_water(x: float, z: float, y := NAN) -> bool:
	return not is_nan(level_at(x, z, y))

## Is (x, z) on a drawn river, canal or stream ribbon (lakes left out)? WorldData.in_water / farmable: the land-cover map
## they read has the lakes and the sea, but not the waterways the map draws as lines.
func in_ribbon(x: float, z: float, y := NAN) -> bool:
	var p := Vector2(x, z)
	var c := _cell(p)
	return _any.has(c) and not is_nan(_ribbon_level(p, c, y))

## (V-014 natural channels) The kind code (KINDS) of a drawn river, canal or stream ribbon within `margin` of (x, z) past
## its drawn edge (+ its kind's bank clearance, CLEAR_*, when `clearance`), or -1 (lakes left out). hd_grass.gd: no card
## leaning over the water, no crop in a bank's strip.
func ribbon_near(x: float, z: float, margin: float, clearance := false) -> int:
	var p := Vector2(x, z)
	var reach := margin + (CLEAR_MAX if clearance else 0.0)
	var c0 := _cell(p - Vector2(reach, reach))
	var c1 := _cell(p + Vector2(reach, reach))
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var segs = _segs.get(Vector2i(cx, cz))
			if segs == null:
				continue
			for i: int in segs:
				var need := seg_hw[i] + margin + (float(CLEAR_BY_KIND[seg_kind[i]]) if clearance else 0.0)
				var a := seg_a[i]
				var ab := seg_b[i] - a
				var l2 := ab.length_squared()
				var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0) if l2 > 0.0 else 0.0
				if p.distance_squared_to(a + ab * t) <= need * need:
					return seg_kind[i]
	return -1

## (V-014) Is (x, z) on a drawn ribbon at least hw_min half wide (a river's or canal's; lakes left out)? water.gd: a
## stream's ribbon ends at a wider water's, not drawn across it.
func in_wide(x: float, z: float, hw_min: float) -> bool:
	var p := Vector2(x, z)
	var segs = _segs.get(_cell(p))
	if segs == null:
		return false
	for i: int in segs:
		if seg_hw[i] < hw_min:
			continue
		var a := seg_a[i]
		var ab := seg_b[i] - a
		var l2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0) if l2 > 0.0 else 0.0
		if p.distance_squared_to(a + ab * t) <= seg_hw[i] * seg_hw[i]:
			return true
	return false

## Signed distance to the drawn water's edge: > 0 outside (to the nearest water), < 0 inside (to the nearest bank);
## `reach` when no water is that near.
func edge_distance(x: float, z: float, reach := 64.0) -> float:
	var p := Vector2(x, z)
	var out := reach        # outside: the nearest water
	var deep := 0.0         # inside: the deepest of the ribbons / lakes it is in (to that one's own edge)
	var shore := {}         # lake -> its nearest edge
	var c0 := _cell(p - Vector2(reach, reach))
	var c1 := _cell(p + Vector2(reach, reach))
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var c := Vector2i(cx, cz)
			if not _any.has(c):
				continue
			var segs = _segs.get(c)
			if segs != null:
				for i: int in segs:
					var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, seg_a[i], seg_b[i])) - seg_hw[i]
					if d < 0.0:
						deep = maxf(deep, -d)
					else:
						out = minf(out, d)
			var eds = _edges.get(c)
			if eds != null:
				for e: int in eds:
					var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, edge_a[e], edge_b[e]))
					shore[edge_lake[e]] = minf(float(shore.get(edge_lake[e], reach)), d)
	var wet := deep > 0.0
	for k in lakes.size():
		if _in_lake(k, p):
			wet = true
			deep = maxf(deep, float(shore.get(k, reach)))
		elif shore.has(k):
			out = minf(out, float(shore[k]))
	return -deep if wet else out

## Any water in or near the box (a quick test before a whole tile's worth)?
func near_box(box: Rect2) -> bool:
	if _any.is_empty():
		return false
	var c0 := _cell(box.position)
	var c1 := _cell(box.end)
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			if _any.has(Vector2i(cx, cz)):
				return true
	return false

## The CELL m cells over the box with any water in or near them, for testing many points quickly: {"c0": the first
## cell, "nx", "nz": cells across and down, "wet": one byte a cell, row by row, 1 = look closer (in_water)}.
func wet_grid(box: Rect2) -> Dictionary:
	var c0 := _cell(box.position)
	var c1 := _cell(box.end)
	var nx := c1.x - c0.x + 1
	var nz := c1.y - c0.y + 1
	var wet := PackedByteArray()
	wet.resize(nx * nz)
	for cz in nz:
		for cx in nx:
			if _any.has(Vector2i(c0.x + cx, c0.y + cz)):
				wet[cz * nx + cx] = 1
	return {"c0": c0, "nx": nx, "nz": nz, "wet": wet}

## Does the rectangle (middle c, unit axes ax and az, half sizes hx and hz) come within `margin` of the drawn water, past
## the bank clearance (CLEAR_*) when `clearance`? y as poly_near.
func rect_near(c: Vector2, ax: Vector2, az: Vector2, hx: float, hz: float, margin := 0.0, y := NAN, clearance := true) -> bool:
	return poly_near(PackedVector2Array([c - ax * hx - az * hz, c + ax * hx - az * hz, c + ax * hx + az * hz, c - ax * hx + az * hz]),
		margin, y, clearance)

## Does the polygon (any shape, in order) come within `margin` of the drawn water: of a ribbon, by its kind's clearance past
## its drawn edge (when `clearance`), always; of a lake, by CLEAR_LAKE past its shore, unless its surface lies more than
## ABOVE below y (the base of what is tested; NAN: always). A polygon wholly in the water, or round it, counts.
func poly_near(poly: PackedVector2Array, margin := 0.0, y := NAN, clearance := true) -> bool:
	var n := poly.size()
	if n == 0 or _any.is_empty():
		return false
	var box := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	var reach := (CLEAR_MAX if clearance else 0.0) + margin
	var c0 := _cell(box.position - Vector2(reach, reach))
	var c1 := _cell(box.end + Vector2(reach, reach))
	var lake_need := (CLEAR_LAKE if clearance else 0.0) + margin
	var lakes_seen := {}
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var c := Vector2i(cx, cz)
			if not _any.has(c):
				continue
			var segs = _segs.get(c)
			if segs != null:
				for i: int in segs:
					var need := seg_hw[i] + margin + (float(CLEAR_BY_KIND[seg_kind[i]]) if clearance else 0.0)
					if _poly_seg_near(poly, box, seg_a[i], seg_b[i], need):
						return true
			var eds = _edges.get(c)
			if eds != null:
				for e: int in eds:
					var k := edge_lake[e]
					if not _counts(float(lakes[k]["level"]), y):
						continue
					if _poly_seg_near(poly, box, edge_a[e], edge_b[e], lake_need):
						return true
			for grid: Dictionary in [_inside, _island, _edge_lakes]:
				var lst = grid.get(c)
				if lst != null:
					for k: int in lst:
						lakes_seen[k] = true
	# wholly inside a lake (none of its shores near): its first corner tells
	for k in lakes_seen:
		if _counts(float(lakes[k]["level"]), y) and _in_lake(int(k), poly[0], y):
			return true
	return false

## Does segment a-b come within `need` of the polygon (its outline, or lying inside it)?
static func _poly_seg_near(poly: PackedVector2Array, box: Rect2, a: Vector2, b: Vector2, need: float) -> bool:
	if minf(a.x, b.x) > box.end.x + need or maxf(a.x, b.x) < box.position.x - need \
			or minf(a.y, b.y) > box.end.y + need or maxf(a.y, b.y) < box.position.y - need:
		return false
	var n := poly.size()
	var n2 := need * need
	for k in n:
		var cp := Geometry2D.get_closest_points_between_segments(poly[k], poly[(k + 1) % n], a, b)
		if cp[0].distance_squared_to(cp[1]) <= n2:
			return true
	return Geometry2D.is_point_in_polygon(a, poly)
