extends Node3D
## HD-2D: industrial estates (owner, 6 Dec 2026: "does the map know when its industrial/warehouse land? could it add
## warehouse/factories?", then "Industrial land only"). Where the map marks landuse=industrial (worlds/<slug>/industrial.json,
## tools/fetch_industrial.py) the roadside houses and gardens give way to:
##   - units: the map's own building outlines in the area (as a clean rectangle when the outline is nearly one), plus
##     made-up sheds where the frontage has none; metal cladding in one of four colours over a brick plinth, a shallow
##     pitched roof with roof lights, roller doors and a steel door on the side facing the road, office windows on bigger
##     units (shaders/hd_industry.gdshader, tiles from tools/make_industrial_pixel_art.py);
##   - a concrete yard from behind a grass strip at the back of the footway out to YARD_REACH;
##   - green palisade fencing along the frontage, with a gap at each unit's gate;
##   - the odd lorry backed up to a roller door.
## The yard is kept clear: scatter.gd drops the builder's instances standing in it (`filter`), hd_cars.gd puts no car,
## bin or garden tree on an industrial frontage (`frontage`), hd_grass.gd stops its cards at the yard (`yard_start`).
## Switch: --no-industry. Off in lite mode. Log lines "HD industry: ...".

const SHADER := preload("res://shaders/hd_industry.gdshader")
const TEX_DIR := "textures_hd2d/industrial"

static var ARGS := OS.get_cmdline_user_args()
static var on := not ARGS.has("--no-industry")

const YARD_REACH := 260.0     # m beyond the road edge: the yard (and the houses it replaces) reaches this far. The map's
                              # industrial land on the owner's routes lies 80-240 m back from the road (6 Dec 2026)
const GRASS_STRIP := 2.5      # m of grass between the back of the footway (or the verge) and the fence
const NO_PAVE := 2.5          # m of verge where there is no footway
const RC := 64.0              # m: cells of the route-sample grid (searched +-5 cells)
const CELL := 4.0             # m: yard ground cells
const CHUNK := 64.0
const FENCE_H := 2.45
const VIS := 1600.0
# tile layers (industrial.json order)
const L_CLAD := [0, 1, 2, 3]
const L_ROOF := 4
const L_ROLLER := 5
const L_WIN := 7
const L_DOOR := 8
const L_YARD := 9
const L_FENCE := 10
const L_FASCIA := 11
const L_TRAILER := 12
const CAB_COLS := [Color(0.62, 0.62, 0.64), Color(0.05, 0.12, 0.32), Color(0.45, 0.04, 0.03), Color(0.85, 0.85, 0.83), Color(0.08, 0.25, 0.12)]

var stats := {}
var _mat: ShaderMaterial
var _st := {}                 # chunk key -> SurfaceTool

# ===================================================================================== the data (shared, cached)

## {"areas": [PackedVector2Array], "boxes": [Rect2], "buildings": [{pts, kind, levels, height}], "grid": {cell: samples}}
static func data(w: WorldData) -> Dictionary:
	if w.has_meta("hd_industry"):
		return w.get_meta("hd_industry")
	var d := {"areas": [], "boxes": [], "buildings": [], "grid": {}}
	w.set_meta("hd_industry", d)
	if not on or Settings.lite:
		return d
	var p := w.dir.path_join("industrial.json")
	if not FileAccess.file_exists(p):
		return d
	var j = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (j is Dictionary):
		return d
	for a in j.get("areas", []):
		var poly := PackedVector2Array()
		for q in a:
			poly.append(Vector2(float(q[0]), float(q[1])))
		if poly.size() >= 3:
			(d["areas"] as Array).append(poly)
			(d["boxes"] as Array).append(_bbox(poly))
	for b in j.get("buildings", []):
		var poly := PackedVector2Array()
		for q in b.get("pts", []):
			poly.append(Vector2(float(q[0]), float(q[1])))
		if poly.size() >= 3:
			(d["buildings"] as Array).append({"pts": poly, "kind": str(b.get("kind", "yes")),
				"levels": float(b.get("levels", 0.0)), "height": float(b.get("height", 0.0))})
	if (d["areas"] as Array).is_empty():
		return d
	var S := WorldData.ROUTE_STRIDE
	var grid := {}
	for i in w.route_n:
		var x := float(w.route[i * S])
		var z := float(w.route[i * S + 2])
		if not _near_box(d["boxes"], x, z, YARD_REACH + 2.0 * RC):
			continue
		var c := Vector2i(floori(x / RC), floori(z / RC))
		var arr: PackedInt32Array = grid.get(c, PackedInt32Array())
		arr.append(i)
		grid[c] = arr
	d["grid"] = grid
	return d

static func _bbox(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for q in poly:
		r = r.expand(q)
	return r

static func _near_box(boxes: Array, x: float, z: float, pad: float) -> bool:
	for r in boxes:
		if (r as Rect2).grow(pad).has_point(Vector2(x, z)):
			return true
	return false

static func in_area(d: Dictionary, x: float, z: float) -> bool:
	var q := Vector2(x, z)
	var boxes: Array = d["boxes"]
	for k in boxes.size():
		if (boxes[k] as Rect2).has_point(q) and Geometry2D.is_point_in_polygon(q, d["areas"][k]):
			return true
	return false

## The nearest route sample to (x, z) within ~5 grid cells (320 m): {ok, i, s, sd, off (m beyond the road edge), edge, out}.
static func edge(w: WorldData, d: Dictionary, x: float, z: float) -> Dictionary:
	var grid: Dictionary = d["grid"]
	var S := WorldData.ROUTE_STRIDE
	var cx := floori(x / RC)
	var cz := floori(z / RC)
	var best := -1
	var bd := 1e18
	for dx in range(-5, 6):
		for dz in range(-5, 6):
			var cell = grid.get(Vector2i(cx + dx, cz + dz))
			if cell == null:
				continue
			for i in (cell as PackedInt32Array):
				var ddx := float(w.route[i * S]) - x
				var ddz := float(w.route[i * S + 2]) - z
				var d2 := ddx * ddx + ddz * ddz
				if d2 < bd:
					bd = d2
					best = i
	if best < 0:
		return {"ok": false}
	var b0 := best * S
	var ip := maxi(best - 1, 0)
	var inx := mini(best + 1, w.route_n - 1)
	var f := Vector2(float(w.route[inx * S] - w.route[ip * S]), float(w.route[inx * S + 2] - w.route[ip * S + 2]))
	if f.length() < 1e-4:
		return {"ok": false}
	f = f.normalized()
	var r := Vector2(-f.y, f.x)            # right = flat_forward.cross(UP)
	var rp := Vector2(float(w.route[b0]), float(w.route[b0 + 2]))
	var lat := (Vector2(x, z) - rp).dot(r)
	var sd := 1.0 if lat >= 0.0 else -1.0
	var hw := float(w.route[b0 + 4])
	return {"ok": true, "i": best, "s": float(w.route[b0 + 7]), "sd": sd, "off": absf(lat) - hw,
		"edge": rp + r * sd * hw, "out": r * sd, "fwd": f}

## Metres beyond the road edge where a yard (and its fence) starts on that side at s.
static func yard_start(w: WorldData, s: float, sd: float) -> float:
	if w.pavement_at(s, sd):
		return WorldData.PAVE_W + w.verge_at(s, sd) + GRASS_STRIP
	return NO_PAVE + GRASS_STRIP

static func in_yard(w: WorldData, x: float, z: float) -> bool:
	var d := data(w)
	if (d["areas"] as Array).is_empty() or not in_area(d, x, z):
		return false
	var q := Vector2(x, z)
	for k in (d["areas"] as Array).size():
		if (d["boxes"][k] as Rect2).has_point(q) and Geometry2D.is_point_in_polygon(q, d["areas"][k]) and _to_outline(d["areas"][k], q) < 3.0:
			return false          # a strip of grass (and whatever the builder put there) round the edge
	var e := edge(w, d, x, z)
	if not bool(e["ok"]):
		return false
	var off: float = e["off"]
	return off >= yard_start(w, e["s"], e["sd"]) - 0.3 and off <= YARD_REACH

## True when the roadside at s on side sd is an industrial frontage (its fence line lies in an industrial area).
static func frontage(w: WorldData, s: float, sd: float) -> bool:
	var d := data(w)
	if (d["areas"] as Array).is_empty():
		return false
	var pose := w.pose_at(s)
	var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP).normalized() * sd
	var p: Vector3 = (pose["pos"] as Vector3) + right * (float(pose["half_width"]) + yard_start(w, s, sd) + 1.0)
	return in_area(d, p.x, p.z)

## For hd_grass.gd: the offset beyond the road edge where its cards must stop on this side (INF: no yard here).
static func grass_end(w: WorldData, s: float, sd: float) -> float:
	return yard_start(w, s, sd) - 0.2 if frontage(w, s, sd) else INF

## scatter.gd: a tile's instances of one type (16 floats each, tile-local at org) with those standing in a yard left out.
static func filter(w: WorldData, org: Vector3, buf: PackedFloat32Array, n: int) -> PackedFloat32Array:
	var d := data(w)
	if (d["areas"] as Array).is_empty() or n == 0:
		return buf
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for i in n:
		var q := Vector2(buf[i * 16 + 3] + org.x, buf[i * 16 + 11] + org.z)
		lo = lo.min(q)
		hi = hi.max(q)
	var any := false
	for r in d["boxes"]:
		if (r as Rect2).intersects(Rect2(lo, hi - lo).grow(1.0)):
			any = true
	if not any:
		return buf
	var keep := PackedFloat32Array()
	var dropped := 0
	for i in n:
		if in_yard(w, buf[i * 16 + 3] + org.x, buf[i * 16 + 11] + org.z):
			dropped += 1
		else:
			keep.append_array(buf.slice(i * 16, i * 16 + 16))
	if dropped > 0:
		w.set_meta("hd_industry_dropped", int(w.get_meta("hd_industry_dropped", 0)) + dropped)
	return keep

# ===================================================================================== build (at world load)

func build(world: WorldData) -> void:
	for c in get_children():
		c.queue_free()
	stats = {}
	_st = {}
	var d := data(world)
	if (d["areas"] as Array).is_empty():
		return
	if not _make_material():
		print("HD industry: no tiles in assets/%s (tools/make_industrial_pixel_art.py): off" % TEX_DIR)
		return
	var t0 := Time.get_ticks_msec()
	var placed: Array = []           # [PackedVector2Array footprint]
	var gates := {-1.0: [], 1.0: []} # side -> [s] of unit gates (gaps in the fence)
	var km := []
	for b in d["buildings"]:
		_map_building(world, d, b, placed, gates)
	_fill_frontage(world, d, placed, gates)
	_fill_areas(world, d, placed, gates)
	_yard(world, d)
	_fence(world, d, gates)
	for sdk in gates:
		var sd: float = sdk
		for s in gates[sd]:
			km.append("%s %.2f" % ["L" if sd < 0.0 else "R", float(s) / 1000.0])
	var made := 0
	for k in _st:
		if not world.owns_xz((float(k.x) + 0.5) * CHUNK, (float(k.y) + 0.5) * CHUNK):
			continue      # (a journey section: the next / previous section draws this part)
		var st: SurfaceTool = _st[k]
		var mesh := st.commit()
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = _mat
		mi.visibility_range_end = VIS
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mi)
		made += 1
	print("HD industry: %d areas; units from the map %d, made-up %d, lorries %d, yard cells %d, fence %.0f m; gates at km %s; %d meshes, %d ms" % [
		(d["areas"] as Array).size(), int(stats.get("map_units", 0)), int(stats.get("new_units", 0)), int(stats.get("lorries", 0)),
		int(stats.get("yard_cells", 0)), float(stats.get("fence_m", 0.0)), str(km), made, Time.get_ticks_msec() - t0])

func _make_material() -> bool:
	if _mat != null:
		return true
	var dir := Settings.assets_dir().path_join(TEX_DIR)
	var j = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("industrial.json")))
	if not (j is Dictionary):
		return false
	var imgs: Array[Image] = []
	for k in (j.get("layers", []) as Array).size():
		var im := Image.load_from_file(dir.path_join("ind_%d.png" % k))
		if im == null or im.is_empty():
			return false
		im.convert(Image.FORMAT_RGBA8)
		im.generate_mipmaps()
		imgs.append(im)
	var arr := Texture2DArray.new()
	if arr.create_from_images(imgs) != OK:
		return false
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter("tiles", arr)
	_mat.set_shader_parameter("ppm", float(j.get("ppm", 32)))
	_mat.set_shader_parameter("tile_size", float(j.get("size", 160)))
	return true

func _tool(p: Vector3) -> SurfaceTool:
	var k := Vector2i(floori(p.x / CHUNK), floori(p.z / CHUNK))
	if not _st.has(k):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_st[k] = st
	return _st[k]

## A quad a-b-c-d (counter-clockwise seen from the front) with UVs ua..ud, tile layer and mode, colour (mode 3).
func _quad(st: SurfaceTool, v: Array, uv: Array, layer: float, mode: float, col := Color.WHITE) -> void:
	var n := ((v[1] as Vector3) - (v[0] as Vector3)).cross((v[3] as Vector3) - (v[0] as Vector3)).normalized()
	for idx in [0, 2, 1, 0, 3, 2]:        # (Godot's front faces wind clockwise; n points out of the face)
		st.set_normal(n)
		st.set_uv(uv[idx])
		st.set_uv2(Vector2(layer, mode))
		st.set_color(col)
		st.add_vertex(v[idx])

func _tri(st: SurfaceTool, v: Array, uv: Array, layer: float, mode: float, col := Color.WHITE) -> void:
	var n := ((v[1] as Vector3) - (v[0] as Vector3)).cross((v[2] as Vector3) - (v[0] as Vector3)).normalized()
	for idx in [0, 2, 1]:
		st.set_normal(n)
		st.set_uv(uv[idx])
		st.set_uv2(Vector2(layer, mode))
		st.set_color(col)
		st.add_vertex(v[idx])

## A wall from ground point a to b (outside on the right when walking a -> b), from y0 up to y1, tiled in metres.
func _wall(st: SurfaceTool, a: Vector2, b: Vector2, y0: float, y1: float, layer: float, mode: float, u0 := 0.0) -> void:
	var L := a.distance_to(b)
	_quad(st, [Vector3(b.x, y0, b.y), Vector3(b.x, y1, b.y), Vector3(a.x, y1, a.y), Vector3(a.x, y0, a.y)],
		[Vector2(u0 + L, 0.0), Vector2(u0 + L, y1 - y0), Vector2(u0, y1 - y0), Vector2(u0, 0.0)], layer, mode)

## A flat panel on a wall face (doors, windows): centre-left point c on the wall line, along unit t, outward n, width w,
## from y0 up h; UV metres from the panel's bottom-left (seen from outside).
func _panel(st: SurfaceTool, c: Vector2, t: Vector2, n: Vector2, w: float, y0: float, h: float, layer: float, mode: float, uw := -1.0) -> void:
	var o := c + n * 0.04
	var a := o
	var b := o + t * w
	var uu := w if uw < 0.0 else uw
	# seen from outside, t runs to the LEFT of the viewer when n points at them for a wall walked with outside on its
	# right; flip u so drawings read the right way round
	_quad(st, [Vector3(b.x, y0, b.y), Vector3(b.x, y0 + h, b.y), Vector3(a.x, y0 + h, a.y), Vector3(a.x, y0, a.y)],
		[Vector2(0.0, 0.0), Vector2(0.0, h), Vector2(uu, h), Vector2(uu, 0.0)], layer, mode)

# ------------------------------------------------------------------------------------------------- units

## The map's building: kept when it stands in the yard zone clear of the road.
func _map_building(w: WorldData, d: Dictionary, b: Dictionary, placed: Array, gates: Dictionary) -> void:
	var poly: PackedVector2Array = b["pts"]
	var c := Vector2.ZERO
	for q in poly:
		c += q
	c /= float(poly.size())
	var e := edge(w, d, c.x, c.y)
	if not bool(e["ok"]) or float(e["off"]) > YARD_REACH:
		return
	var arms := w.arms_between(float(e["s"]) - 80.0, float(e["s"]) + 80.0)
	for q in poly:
		if w.on_road(q.x, q.y, 2.0) or w.on_arms(arms, q.x, q.y) or w.in_box(q.x, q.y, 2.0):
			stats["map_refused"] = int(stats.get("map_refused", 0)) + 1
			return
		var eq := edge(w, d, q.x, q.y)
		if bool(eq["ok"]) and float(eq["off"]) < yard_start(w, eq["s"], eq["sd"]) + 0.5:
			stats["map_refused"] = int(stats.get("map_refused", 0)) + 1
			return
	var ob := _obb(poly)
	var area := absf(_poly_area(poly))
	var h := float(b["height"])
	if h <= 0.0 and float(b["levels"]) > 0.0:
		h = float(b["levels"]) * 3.8 + 1.0
	if h <= 0.0:
		h = 4.5 if area < 150.0 else (6.0 if area < 600.0 else (7.5 if area < 2500.0 else 9.0))
	var rect: PackedVector2Array = ob["pts"]
	var use_rect := area >= 0.72 * float(ob["area"])
	# The route itself must not pass through or beside it (owner, 10 Dec 2026, C2C s09 km 3.0: "we have gone inside a
	# building"): a 287 m outline with 14 corners had the path running between two corners, which the corner test missed.
	if _over_route(w, rect if use_rect else poly, ROUTE_CLEAR):
		stats["map_refused"] = int(stats.get("map_refused", 0)) + 1
		return
	var hseed := absi(hash(Vector2i(int(c.x), int(c.y))))
	if use_rect:
		_unit(w, d, ob, h, hseed, gates, e)
		placed.append(rect)
	else:
		_flat_unit(w, d, poly, h, hseed, e)
		placed.append(poly)
	stats["map_units"] = int(stats.get("map_units", 0)) + 1

const ROUTE_CLEAR := 3.0      # m beyond the road edge a map building's walls must keep

## True when any route sample lies inside the footprint or within its half width + margin of a wall.
func _over_route(w: WorldData, poly: PackedVector2Array, margin: float) -> bool:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in poly:
		lo = lo.min(q)
		hi = hi.max(q)
	var pad := margin + 12.0
	var n := poly.size()
	var S := WorldData.ROUTE_STRIDE
	for i in w.route_n:
		var x := float(w.route[i * S])
		var z := float(w.route[i * S + 2])
		if x < lo.x - pad or x > hi.x + pad or z < lo.y - pad or z > hi.y + pad:
			continue
		var p := Vector2(x, z)
		if Geometry2D.is_point_in_polygon(p, poly):
			return true
		var need := float(w.route[i * S + 4]) + margin
		for k in n:
			var cp := Geometry2D.get_closest_point_to_segment(p, poly[k], poly[(k + 1) % n])
			if cp.distance_to(p) < need:
				return true
	return false

## Made-up sheds along the frontage where the map has no building near the road.
func _fill_frontage(w: WorldData, d: Dictionary, placed: Array, gates: Dictionary) -> void:
	var S := WorldData.ROUTE_STRIDE
	for sd_v in [-1.0, 1.0]:
		var sd: float = sd_v
		var i := 0
		while i < w.route_n:
			var s := float(w.route[i * S + 7])
			if not _near_box(d["boxes"], float(w.route[i * S]), float(w.route[i * S + 2]), YARD_REACH) or float(w.route[i * S + 6]) > 0.5 \
					or not frontage(w, s, sd):
				i += 3
				continue
			var rng := RandomNumberGenerator.new()
			rng.seed = int(s * 10.0) * 17 + (5 if sd > 0.0 else 9)
			var ok := false
			for attempt in 3:
				var W := rng.randf_range(22.0, 38.0) * (1.0 - 0.25 * attempt)
				var D := rng.randf_range(18.0, 30.0) * (1.0 - 0.25 * attempt)
				var setback := rng.randf_range(11.0, 16.0)
				var pose := w.pose_at(s + W * 0.5)
				var f: Vector3 = pose["flat_forward"]
				var fv := Vector2(f.x, f.z).normalized()
				var rv := Vector2(-fv.y, fv.x) * sd
				var base: Vector3 = pose["pos"]
				var off: float = float(pose["half_width"]) + yard_start(w, s + W * 0.5, sd) + setback + D * 0.5
				var c := Vector2(base.x, base.z) + rv * off
				var ob := {"c": c, "ex": fv, "ey": rv, "L": W * 0.5, "B": D * 0.5}
				ob["pts"] = _rect_pts(ob)
				if _fits(w, d, ob, placed):
					var e := edge(w, d, c.x, c.y)
					var h := 6.0 if W * D < 700.0 else 7.5
					_unit(w, d, ob, h, absi(hash(Vector2i(int(c.x), int(c.y)))), gates, e)
					placed.append(ob["pts"])
					stats["new_units"] = int(stats.get("new_units", 0)) + 1
					i += int((W + rng.randf_range(8.0, 16.0)) / 2.0)
					ok = true
					break
			if not ok:
				i += 4

## Made-up sheds over the rest of each area within YARD_REACH of the road: a grid along the area's own long side,
## a unit of 24-60 x 18-36 m tried at each node, kept when it fits (in the yard, clear of roads and 7 m from others).
func _fill_areas(w: WorldData, d: Dictionary, placed: Array, gates: Dictionary) -> void:
	for k in (d["areas"] as Array).size():
		var poly: PackedVector2Array = d["areas"][k]
		var ab := _obb(poly)
		var ex: Vector2 = ab["ex"]
		var ey: Vector2 = ab["ey"]
		var c0: Vector2 = ab["c"]
		var rng := RandomNumberGenerator.new()
		rng.seed = 4242 + k * 101
		var u := -float(ab["L"])
		while u < float(ab["L"]):
			var step_u := rng.randf_range(44.0, 62.0)
			var v := -float(ab["B"])
			while v < float(ab["B"]):
				var step_v := rng.randf_range(34.0, 46.0)
				var c := c0 + ex * (u + step_u * 0.5) + ey * (v + step_v * 0.5)
				if in_area(d, c.x, c.y):
					for attempt in 2:
						var W := rng.randf_range(24.0, 60.0) * (1.0 - 0.35 * attempt)
						var D := rng.randf_range(18.0, 36.0) * (1.0 - 0.35 * attempt)
						var ob := {"c": c, "ex": ex, "ey": ey, "L": W * 0.5, "B": D * 0.5}
						ob["pts"] = _rect_pts(ob)
						if _fits(w, d, ob, placed):
							var e := edge(w, d, c.x, c.y)
							var h := 6.0 if W * D < 700.0 else (7.5 if W * D < 1500.0 else 9.0)
							_unit(w, d, ob, h, absi(hash(Vector2i(int(c.x), int(c.y)))), gates, e)
							placed.append(ob["pts"])
							stats["new_units"] = int(stats.get("new_units", 0)) + 1
							break
				v += step_v
			u += step_u

func _rect_pts(ob: Dictionary) -> PackedVector2Array:
	var c: Vector2 = ob["c"]
	var ex: Vector2 = ob["ex"] * float(ob["L"])
	var ey: Vector2 = ob["ey"] * float(ob["B"])
	return PackedVector2Array([c - ex - ey, c + ex - ey, c + ex + ey, c - ex + ey])

func _fits(w: WorldData, d: Dictionary, ob: Dictionary, placed: Array) -> bool:
	var pts: PackedVector2Array = ob["pts"]
	var c: Vector2 = ob["c"]
	var test := Array(pts)
	for k in 4:
		test.append((pts[k] + pts[(k + 1) % 4]) * 0.5)
	test.append(c)
	var e0 := edge(w, d, c.x, c.y)
	if not bool(e0["ok"]):
		return false
	var arms := w.arms_between(float(e0["s"]) - 80.0, float(e0["s"]) + 80.0)
	for q in test:
		var p: Vector2 = q
		if not in_yard(w, p.x, p.y) or w.on_road(p.x, p.y, 3.0) or w.on_arms(arms, p.x, p.y) or w.in_box(p.x, p.y, 3.0):
			return false
	# (V-013) no unit in or by the water the game draws, with the bank clearance (water_map.gd)
	if w.water_map().poly_near(pts):
		return false
	var grown := Geometry2D.offset_polygon(pts, 7.0)
	for other in placed:
		var op: PackedVector2Array = other
		if not Geometry2D.intersect_polygons(grown[0] if not grown.is_empty() else pts, op).is_empty():
			return false
	return true

## Oriented bounding box of a footprint: {c, ex (unit, the longer side), ey, L, B (half sizes), area, pts}.
func _obb(poly: PackedVector2Array) -> Dictionary:
	var best := {}
	var ba := INF
	for k in poly.size():
		var t := poly[(k + 1) % poly.size()] - poly[k]
		if t.length() < 0.5:
			continue
		t = t.normalized()
		var nn := Vector2(-t.y, t.x)
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for q in poly:
			var a := Vector2(q.dot(t), q.dot(nn))
			lo = lo.min(a)
			hi = hi.max(a)
		var sz := hi - lo
		if sz.x * sz.y < ba:
			ba = sz.x * sz.y
			var mid := (lo + hi) * 0.5
			var c := t * mid.x + nn * mid.y
			if sz.x >= sz.y:
				best = {"c": c, "ex": t, "ey": nn, "L": sz.x * 0.5, "B": sz.y * 0.5}
			else:
				best = {"c": c, "ex": nn, "ey": -t, "L": sz.y * 0.5, "B": sz.x * 0.5}
	best["area"] = ba
	best["pts"] = _rect_pts(best)
	return best

static func _poly_area(p: PackedVector2Array) -> float:
	var a := 0.0
	for k in p.size():
		var q := p[(k + 1) % p.size()]
		a += p[k].x * q.y - q.x * p[k].y
	return a * 0.5

func _ground(w: WorldData, pts: Array) -> Vector2:
	var lo := INF
	var hi := -INF
	for q in pts:
		var y := Road._gh(w, (q as Vector2).x, (q as Vector2).y)
		lo = minf(lo, y)
		hi = maxf(hi, y)
	return Vector2(lo, hi)

## A rectangular unit with a shallow pitched roof (ridge along ex), doors and windows on the side facing the road.
func _unit(w: WorldData, d: Dictionary, ob: Dictionary, h: float, hseed: int, gates: Dictionary, e: Dictionary) -> void:
	var c: Vector2 = ob["c"]
	var ex: Vector2 = ob["ex"]
	var ey: Vector2 = ob["ey"]
	var L: float = ob["L"]
	var B: float = ob["B"]
	var P := [c - ex * L - ey * B, c + ex * L - ey * B, c + ex * L + ey * B, c - ex * L + ey * B]
	# make the corners run counter-clockwise seen from above (+Y): outside on the right when walking k -> k+1
	if _poly_area(PackedVector2Array(P)) > 0.0:
		P.reverse()
	var g := _ground(w, P + [c])
	var y0 := g.x - 0.25
	var eave := g.y + h
	var rise := B * tan(deg_to_rad(6.0 if B < 22.0 else 4.0))
	var ridge := eave + rise
	var clad: float = L_CLAD[[0, 0, 0, 1, 1, 2, 2, 3, 3, 0][hseed % 10]]
	var st := _tool(Vector3(c.x, 0.0, c.y))
	# road side: the wall whose outward normal points most towards the road
	var to_road := ((e["edge"] as Vector2) - c).normalized() if bool(e.get("ok", false)) else -ey
	var face := 0
	var fd := -INF
	for k in 4:
		var a: Vector2 = P[k]
		var b: Vector2 = P[(k + 1) % 4]
		var t := (b - a).normalized()
		var n := Vector2(t.y, -t.x)         # outward (right of a -> b, corners counter-clockwise from above)
		if n.dot(c - (a + b) * 0.5) > 0.0:
			n = -n
		if n.dot(to_road) > fd:
			fd = n.dot(to_road)
			face = k
	for k in 4:
		var a: Vector2 = P[k]
		var b: Vector2 = P[(k + 1) % 4]
		var t := (b - a).normalized()
		var n := Vector2(t.y, -t.x)
		if n.dot(c - (a + b) * 0.5) > 0.0:
			n = -n
		# walls: outside on the right when walking a -> b means the quad a-top-b faces n; _wall builds it facing
		# (b - a) x up, so walk the edge so that that is n
		var aa := a
		var bb := b
		if Vector3(bb.x - aa.x, 0.0, bb.y - aa.y).cross(Vector3.UP).dot(Vector3(n.x, 0.0, n.y)) > 0.0:
			aa = b
			bb = a
		_wall(st, aa, bb, y0, eave, clad, 2.0)
		var along_ridge := absf(t.dot(ex)) > 0.7
		if not along_ridge:
			# gable: a triangle up to the ridge
			var m := (aa + bb) * 0.5
			var wlen := aa.distance_to(bb)
			_tri(st, [Vector3(bb.x, eave, bb.y), Vector3(m.x, ridge, m.y), Vector3(aa.x, eave, aa.y)],
				[Vector2(wlen, eave - y0), Vector2(wlen * 0.5, ridge - y0), Vector2(0.0, eave - y0)], clad, 0.0)
		# fascia band under the eaves on the long sides
		if along_ridge:
			_wall(st, aa + n * 0.05, bb + n * 0.05, eave - 0.45, eave, L_FASCIA, 0.0)
		if k == face:
			_dress_face(w, st, aa, bb, n, y0, eave, hseed, ob, gates, e)
	# roof: two slopes from the ridge out past the walls (0.35 m overhang), roof-light sheets in the tile
	var ov := 0.35
	var r0 := c - ex * (L + 0.3)
	var r1 := c + ex * (L + 0.3)
	var drop := ov * rise / maxf(B, 0.1)
	for sgn_v in [-1.0, 1.0]:
		var sgn: float = sgn_v
		var o := ey * sgn * (B + ov)
		var slope := sqrt((B + ov) * (B + ov) + (rise + drop) * (rise + drop))
		var v := [Vector3(r0.x, ridge, r0.y), Vector3(r1.x, ridge, r1.y), Vector3(r1.x + o.x, eave - drop, r1.y + o.y), Vector3(r0.x + o.x, eave - drop, r0.y + o.y)]
		var uv := [Vector2(0.0, slope), Vector2(2.0 * L + 0.6, slope), Vector2(2.0 * L + 0.6, 0.0), Vector2(0.0, 0.0)]
		if ((v[1] as Vector3) - (v[0] as Vector3)).cross((v[3] as Vector3) - (v[0] as Vector3)).y < 0.0:
			v.reverse()
			uv.reverse()
		_quad(st, v, uv, L_ROOF, 0.0)
	# ridge cap
	var cap := Color(0.22, 0.23, 0.25)
	var ch := ey * 0.25
	_quad(st, [Vector3(r0.x - ch.x, ridge - 0.02, r0.y - ch.y), Vector3(r0.x, ridge + 0.08, r0.y), Vector3(r1.x, ridge + 0.08, r1.y), Vector3(r1.x - ch.x, ridge - 0.02, r1.y - ch.y)],
		[Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], 0.0, 3.0, cap)
	_quad(st, [Vector3(r1.x + ch.x, ridge - 0.02, r1.y + ch.y), Vector3(r1.x, ridge + 0.08, r1.y), Vector3(r0.x, ridge + 0.08, r0.y), Vector3(r0.x + ch.x, ridge - 0.02, r0.y + ch.y)],
		[Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], 0.0, 3.0, cap)

## Doors, office windows and a lorry on the road-facing wall a -> b (outward n).
func _dress_face(w: WorldData, st: SurfaceTool, a: Vector2, b: Vector2, n: Vector2, y0: float, eave: float, hseed: int,
		ob: Dictionary, gates: Dictionary, e: Dictionary) -> void:
	var wlen := a.distance_to(b)
	var t := (b - a) / maxf(wlen, 1e-3)
	var rng := RandomNumberGenerator.new()
	rng.seed = hseed
	var office := 0.0
	if float(ob["L"]) * float(ob["B"]) * 4.0 > 600.0 and wlen > 18.0:
		office = minf(9.0 + float(rng.randi() % 3), wlen * 0.35)
	# office windows at the a end: two bands (ground and first floor) when the wall is tall enough
	if office > 0.0:
		var ga := Road._gh(w, a.x + t.x * office * 0.5, a.y + t.y * office * 0.5)
		_panel(st, a + t * 0.6, t, n, office - 1.2, ga + 0.9, 1.4, L_WIN, 0.0)
		if eave - ga > 6.0:
			_panel(st, a + t * 0.6, t, n, office - 1.2, ga + 3.9, 1.4, L_WIN, 0.0)
		# Projecting metal window hoods and brick piers.
		var hood := a + t * (office * 0.5)
		for level in [2.42, 5.42]:
			if ga + level + 0.18 < eave:
				_box(st, hood + n * 0.04, hood + n * 0.47, t, office * 0.5 - 0.35, ga + level, ga + level + 0.16, -1.0, Color(0.19,0.23,0.31))
		for edge_u in [0.38, office - 0.38]:
			var pier: Vector2 = a + t * float(edge_u)
			_box(st, pier, pier + n * 0.22, t, 0.17, ga - 0.12, eave - 0.12, -1.0, Color(0.54,0.29,0.21))
	# a steel door just past the office (or near the a end)
	var dpos := office + 0.8
	var gd := Road._gh(w, a.x + t.x * (dpos + 0.5), a.y + t.y * (dpos + 0.5))
	_panel(st, a + t * dpos, t, n, 1.0, gd, 2.1, L_DOOR, 1.0)
	# roller doors spread over the rest
	var tall := eave - Road._gh(w, (a.x + b.x) * 0.5, (a.y + b.y) * 0.5) >= 5.4
	var start := dpos + 2.5
	var room := wlen - start - 1.5
	var nd := clampi(int(room / 11.0), 0, 4) if tall else 0
	var first_door := Vector2.INF
	for k in nd:
		var u := start + room * (float(k) + 0.5) / float(nd) - 2.0
		var p := a + t * u
		var gy := Road._gh(w, p.x + t.x * 2.0, p.y + t.y * 2.0)
		_panel(st, p, t, n, 4.0, gy, 4.5, L_ROLLER, 1.0)
		var dock := p + t * 2.0
		_box(st, dock + n * 0.05, dock + n * 0.92, t, 2.32, gy + 4.56, gy + 4.79, -1.0, Color(0.18,0.21,0.29))
		for dir in [-1.0, 1.0]:
			var post := dock + t * float(dir) * 2.21 + n * 0.55
			for stripe in 4:
				var shade := Color(0.95,0.63,0.16) if stripe % 2 == 1 else Color(0.15,0.13,0.19)
				_box(st, post, post + n * 0.19, t, 0.11, gy + stripe * 0.29, gy + (stripe+1)*0.29, -1.0, shade)
		if k == 0:
			first_door = p + t * 2.0
	# the unit's gate in the fence: opposite the middle of this wall
	var mid := (a + b) * 0.5
	var em := edge(w, data(w), mid.x, mid.y)
	if bool(em["ok"]):
		(gates[float(em["sd"])] as Array).append(float(em["s"]))
	# a lorry backed up to the first roller door on bigger units
	if first_door != Vector2.INF and float(ob["L"]) * float(ob["B"]) * 4.0 > 700.0 and rng.randf() < 0.7:
		_lorry(w, st, first_door, n, rng)

func _lorry(w: WorldData, st: SurfaceTool, door: Vector2, n: Vector2, rng: RandomNumberGenerator) -> void:
	var long := 13.6
	var cab := 2.4
	for tries in 2:
		var total := 1.0 + long + 0.3 + cab
		var ok := true
		for fv in [1.5, total * 0.5, total + 0.5]:
			var f: float = fv
			var q := door + n * f
			if not in_yard(w, q.x, q.y) or w.on_road(q.x, q.y, 3.0):
				ok = false
		if ok:
			break
		long = 7.0          # a rigid box van instead
		if tries == 1:
			return
	var tside := Vector2(-n.y, n.x)
	var gy := Road._gh(w, door.x + n.x * 6.0, door.y + n.y * 6.0)
	var t0 := door + n * 1.0
	var t1 := t0 + n * long
	var half := 1.27
	# trailer body (sides in the ribbed panel tile, ends and roof plain)
	_box(st, t0, t1, tside, half, gy + 1.15, gy + 3.95, L_TRAILER, Color(0.88, 0.89, 0.86))
	# chassis and wheels
	_box(st, t0 + n * 0.2, t1 + n * 2.6, tside, 0.55, gy + 0.55, gy + 1.15, -1.0, Color(0.08, 0.08, 0.09))
	for fv in [0.9, 2.2, 3.5]:
		var f: float = fv
		_box(st, t0 + n * (f - 0.5), t0 + n * (f + 0.5), tside, half - 0.05, gy, gy + 1.0, -1.0, Color(0.03, 0.03, 0.035))
	# cab
	var c0 := t1 + n * 0.3
	var c1 := c0 + n * cab
	var cc: Color = CAB_COLS[rng.randi() % CAB_COLS.size()]
	_box(st, c0, c1, tside, 1.25, gy + 1.0, gy + 3.7, -1.0, cc)
	_box(st, c1 - n * 0.02, c1 + n * 0.03, tside, 1.05, gy + 2.3, gy + 3.4, -1.0, Color(0.06, 0.08, 0.11))  # windscreen
	_box(st, c0 + n * 0.3, c0 + n * 1.3, tside, 1.2, gy, gy + 1.0, -1.0, Color(0.03, 0.03, 0.035))
	_box(st, c1 - n * 0.9, c1 - n * 0.0, tside, 1.2, gy, gy + 1.0, -1.0, Color(0.03, 0.03, 0.035))
	stats["lorries"] = int(stats.get("lorries", 0)) + 1

## A box from end point p0 to p1 (centre line on the ground), half width hw across (unit `side`), from y0 to y1. Sides use
## tile `layer` (UV metres) when layer >= 0; everything else plain colour.
func _box(st: SurfaceTool, p0: Vector2, p1: Vector2, side: Vector2, hw: float, y0: float, y1: float, layer: float, col: Color) -> void:
	var a0 := p0 - side * hw
	var a1 := p1 - side * hw
	var b0 := p0 + side * hw
	var b1 := p1 + side * hw
	var L := p0.distance_to(p1)
	var h := y1 - y0
	var z := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
	var lm := layer if layer >= 0.0 else 0.0
	var md := 0.0 if layer >= 0.0 else 3.0
	var sv := [Vector2(0, 0), Vector2(0, h), Vector2(L, h), Vector2(L, 0)]
	_quad(st, [Vector3(a0.x, y0, a0.y), Vector3(a0.x, y1, a0.y), Vector3(a1.x, y1, a1.y), Vector3(a1.x, y0, a1.y)], sv if layer >= 0.0 else z, lm, md, col)
	_quad(st, [Vector3(b1.x, y0, b1.y), Vector3(b1.x, y1, b1.y), Vector3(b0.x, y1, b0.y), Vector3(b0.x, y0, b0.y)], sv if layer >= 0.0 else z, lm, md, col)
	_quad(st, [Vector3(a0.x, y1, a0.y), Vector3(b0.x, y1, b0.y), Vector3(b1.x, y1, b1.y), Vector3(a1.x, y1, a1.y)], z, 0.0, 3.0, col)
	_quad(st, [Vector3(b0.x, y0, b0.y), Vector3(b0.x, y1, b0.y), Vector3(a0.x, y1, a0.y), Vector3(a0.x, y0, a0.y)], z, 0.0, 3.0, col)
	_quad(st, [Vector3(a1.x, y0, a1.y), Vector3(a1.x, y1, a1.y), Vector3(b1.x, y1, b1.y), Vector3(b1.x, y0, b1.y)], z, 0.0, 3.0, col)

## A unit whose map outline is no rectangle: its walls as mapped, a fascia band at the top, a flat roof.
func _flat_unit(w: WorldData, d: Dictionary, poly: PackedVector2Array, h: float, hseed: int, e: Dictionary) -> void:
	var pts := Array(poly)
	var g := _ground(w, pts)
	var y0 := g.x - 0.25
	var top := g.y + h
	var clad: float = L_CLAD[hseed % 4]
	var c := Vector2.ZERO
	for q in poly:
		c += q
	c /= float(poly.size())
	var st := _tool(Vector3(c.x, 0.0, c.y))
	var ccw := _poly_area(poly) > 0.0
	var u := 0.0
	for k in poly.size():
		var a := poly[k]
		var b := poly[(k + 1) % poly.size()]
		var aa := a if not ccw else b
		var bb := b if not ccw else a
		_wall(st, aa, bb, y0, top - 0.6, clad, 2.0, u)
		_wall(st, aa, bb, top - 0.6, top + 0.3, L_FASCIA, 0.0, u)
		u += a.distance_to(b)
	var tri := Geometry2D.triangulate_polygon(poly)
	for k in range(0, tri.size(), 3):
		var v := [poly[tri[k]], poly[tri[k + 1]], poly[tri[k + 2]]]
		var v3 := v.map(func(q): return Vector3(q.x, top + 0.15, q.y))
		var uvs := v.map(func(q): return q)
		if ((v3[1] as Vector3) - (v3[0] as Vector3)).cross((v3[2] as Vector3) - (v3[0] as Vector3)).y < 0.0:
			v3.reverse()
			uvs.reverse()
		_tri(st, v3, uvs, L_ROOF, 0.0)

# ------------------------------------------------------------------------------------------------- yard and fence

const BORDER := 6.0           # m of grass left inside an area's outline

static func _to_outline(poly: PackedVector2Array, q: Vector2) -> float:
	var best := INF
	for k in poly.size():
		best = minf(best, q.distance_to(Geometry2D.get_closest_point_to_segment(q, poly[k], poly[(k + 1) % poly.size()])))
	return best

func _yard(w: WorldData, d: Dictionary) -> void:
	var n := 0
	for k in (d["areas"] as Array).size():
		var r: Rect2 = d["boxes"][k]
		var poly: PackedVector2Array = d["areas"][k]
		for gx in range(floori(r.position.x / CELL), floori(r.end.x / CELL) + 1):
			for gz in range(floori(r.position.y / CELL), floori(r.end.y / CELL) + 1):
				var x0 := float(gx) * CELL
				var z0 := float(gz) * CELL
				var cx := x0 + 0.5 * CELL
				var cz := z0 + 0.5 * CELL
				if not Geometry2D.is_point_in_polygon(Vector2(cx, cz), poly) or _to_outline(poly, Vector2(cx, cz)) < BORDER or not in_yard(w, cx, cz) 						or w.on_road(cx, cz, 2.5) or w.in_box(cx, cz, 2.5):
					continue
				var e := edge(w, d, cx, cz)
				if float(e["off"]) < 30.0 and w.on_arms(w.arms_between(float(e["s"]) - 60.0, float(e["s"]) + 60.0), cx, cz):
					continue
				var q := [Vector2(x0, z0), Vector2(x0, z0 + CELL), Vector2(x0 + CELL, z0 + CELL), Vector2(x0 + CELL, z0)]
				var v := []
				for pv in q:
					var p: Vector2 = pv
					v.append(Vector3(p.x, Road._gh(w, p.x, p.y) + 0.06, p.y))
				_quad(_tool(v[0]), v, q, L_YARD, 0.0)
				n += 1
	stats["yard_cells"] = n

func _fence(w: WorldData, d: Dictionary, gates: Dictionary) -> void:
	var S := WorldData.ROUTE_STRIDE
	var total := 0.0
	for sd_v in [-1.0, 1.0]:
		var sd: float = sd_v
		var prev := Vector3.INF
		var u := 0.0
		for i in w.route_n:
			var x := float(w.route[i * S])
			var z := float(w.route[i * S + 2])
			if not _near_box(d["boxes"], x, z, 20.0) or float(w.route[i * S + 6]) > 0.5:
				prev = Vector3.INF
				continue
			var s := float(w.route[i * S + 7])
			var pose := w.pose_at(s)
			var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP).normalized()
			var p: Vector3 = (pose["pos"] as Vector3) + right * sd * (float(pose["half_width"]) + yard_start(w, s, sd) - 0.2)
			var ok := in_area(d, p.x, p.z) and not w.on_arms(w.arms_between(s - 10.0, s + 10.0), p.x, p.z) \
					and not w.in_box(p.x, p.z, 2.0) and not w.on_road(p.x, p.z, 1.0) and not w.on_bridge(s)
			for gs in gates[sd]:
				if absf(float(gs) - s) < 4.5:
					ok = false
			if not ok:
				prev = Vector3.INF
				continue
			p.y = Road._gh(w, p.x, p.z) - 0.05
			if prev != Vector3.INF and prev.distance_to(p) < 3.5:
				var L := Vector2(prev.x, prev.z).distance_to(Vector2(p.x, p.z))
				var v := [Vector3(prev.x, prev.y, prev.z), Vector3(prev.x, prev.y + FENCE_H, prev.z), Vector3(p.x, p.y + FENCE_H, p.z), Vector3(p.x, p.y, p.z)]
				_quad(_tool(p), v, [Vector2(u, 0.0), Vector2(u, FENCE_H), Vector2(u + L, FENCE_H), Vector2(u + L, 0.0)], L_FENCE, 4.0)
				u += L
				total += L
			prev = p
	stats["fence_m"] = total

