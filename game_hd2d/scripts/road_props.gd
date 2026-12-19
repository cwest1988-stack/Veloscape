extends Node3D
## Roadside props placed along the route at load time from the drop-in models (no world rebuild
## needed): gully drains with their kerb at frequent intervals along both edges, clusters of
## roadworks cones, bus shelters on town pavements, and give-way
## signs at the mouths of side roads. Positions come from a hash of the route distance, so the same
## route always gets the same props. Each type needs its model in assets/models/<slot>/ (slots
## drain, cone, bus_stop, give_way in models.gd); a missing model just leaves that type out.
## Also (14 Nov 2026): a litter bin beside most bus shelters, and pillar post boxes on the pavement
## at side-road corners in towns and villages. Everything keeps clear of street_xings.gd's
## crossings and signal junctions, and signalled side roads get no give-way sign.
## Instances are grouped into short chunks with a near (detailed) and a far (simplified)
## MultiMesh each, so distant props cost little. Use via preload("res://scripts/road_props.gd").

const DRAIN_STEP_TOWN := 22.0     # m between drains (alternating sides) in towns
const DRAIN_STEP_ROAD := 38.0     # elsewhere
const CONE_H := 0.75              # cone height (m)
const BUS_H_TOWN := 2.6           # shelter height incl. the bus-stop flag (m)
const SIGN_H := 2.3               # give-way sign, ground to top of the triangle (m)
const BIN_H := 1.0                # litter bin height (m)
const POST_H := 1.65              # pillar post box height (m)
const Xings := preload("res://scripts/street_xings.gd")
const CHUNK := 50.0               # m of route per drain chunk
# [near range end, far range end] (m)
const RANGES := {"drain": [35.0, 120.0], "cone": [60.0, 260.0], "bus_stop": [120.0, 480.0], "give_way": [80.0, 300.0],
	"litter_bin": [60.0, 220.0], "post_box": [80.0, 320.0],
	"phone_box": [120.0, 480.0], "bench": [70.0, 260.0], "grit_bin": [70.0, 260.0], "street_cabinet": [70.0, 260.0],
	"skip": [90.0, 360.0], "speed_camera": [100.0, 400.0],
	"bollard": [60.0, 200.0], "lamp_box": [70.0, 260.0], "milestone": [50.0, 180.0], "road_barrier": [80.0, 300.0],
	"temp_signal": [100.0, 400.0], "chevron": [120.0, 480.0], "chevron_l": [120.0, 480.0],
	"dog_bin": [60.0, 220.0], "planter": [70.0, 260.0], "log_pile": [90.0, 360.0],
	"egg_stall": [90.0, 360.0], "pheasant": [40.0, 150.0], "rw_sign": [80.0, 320.0], "war_memorial": [150.0, 600.0]}
# Pixel-art street furniture (owner, 5 Dec 2026: "making things you see on a british road/street/lane"). The models
# are real size (models.gd fit "real"): these are only footprints (m) for spacing, half the length along the road.
const PHONE_GAP := 1050.0         # m of route at least between red phone boxes (x 1..2 by hash): rare now, as in life
const CABINET_GAP := 280.0        # green street cabinets (broadband / BT): one every 280-560 m of town pavement
const BENCH_GAP := 420.0          # benches backed against the garden walls: every 420-840 m of town pavement
const GRIT_GRADE := 0.045         # yellow grit bins where the road climbs or drops at least this steeply
const GRIT_GAP := 500.0           # ... at least this far apart (x 1..1.8)
const SPEEDCAM_GAP := 3500.0     # yellow speed cameras on the wider roads: one every 3.5-7 km
const SKIP_SHARE := 0.1           # of the drives without a car (hd_cars.gd SHARE): a builder's skip instead
# batch 3 (5 Dec 2026)
const BOLLARD_SHARE := 0.45       # town side-road corners with a short row of black bollards along the kerb
const LAMPBOX_SHARE := 0.35       # rural side roads with a lamp-box post box on a pole beside the mouth
const LAMPBOX_GAP := 1500.0       # ... at least this far apart
const MILE := 1609.344            # milestones on rural verges, one a mile (where there is room)
const CHEVRON_TURN := 0.9         # rad of heading change over 50 m (about 52 deg) = a bend sharp enough for chevrons
const CHEVRON_K := 1.4            # the board model is 1.5 m wide, 1.26 m tall: real ones stand ~1.8 m with a 2 m board
const SIGNAL_SHARE := 0.5         # cone lines (5+ cones) with temporary traffic lights at either end
# batch 4 (5 Dec 2026)
const DOGBIN_GAP := 650.0         # red dog-waste bins at the back of town pavements: every 650-1300 m
const PLANTER_GAP := 380.0        # wooden flower planters (villages and town streets): every 380-760 m
const LOGPILE_GAP := 900.0        # stacked logs on woodland verges: every 0.9-2.2 km of woods
# batch 5 (5 Dec 2026)
const EGGSTALL_SHARE := 0.45      # farm-track mouths (arm kind "access") out in the country with an egg / honesty stall
const EGGSTALL_GAP := 2200.0      # ... at least this far apart
const PHEASANT_GAP := 650.0       # pheasants on country verges: a cock (now and then 2-3) every 650-1450 m
const RWSIGN_AHEAD := 32.0        # "road works" triangle on its A-frame this far before a cone line, for each way
const VILLAGE_MAX := 650.0        # a built-up stretch (pavement either side, gaps < 60 m) up to this long is a village

var world: WorldData
var _meshes := {}                 # slot -> {near, far}
var _chunks := {}                 # "slot:key" -> Array[Transform3D]
var counts := {}
var _stops: Array = []            # bus stops placed: {s, side, p, right, fwd, h}
var _back: Array = []             # back-of-pavement spots taken: [s, side, half length]

func build(w: WorldData, models: CustomModels) -> void:
	for c in get_children():
		c.queue_free()
	_chunks.clear()
	counts.clear()
	_meshes.clear()
	_stops.clear()
	_back.clear()
	where.clear()
	world = w
	if world != null:
		world.set_meta("bus_stops", [])
		# (spots other scripts keep clear for good, e.g. furniture.gd farmyards, survive the reset)
		world.set_meta("grass_clear", (world.get_meta("grass_clear_fixed", {}) as Dictionary).duplicate(true))
	for slot in RANGES:
		if models.has(slot):
			_meshes[slot] = models.variants[slot][0]
	if models.has("chevron"):     # (two variants: the right-pointing board first, its mirror image "chevronl")
		for v in models.variants["chevron"]:
			if str(v.get("name", "")).contains("chevronl"):
				_meshes["chevron_l"] = v
			else:
				_meshes["chevron"] = v
	if world == null or _meshes.is_empty():
		return
	if _meshes.has("drain"):
		_place_drains()
	if _meshes.has("cone"):
		_place_cones()
	if _meshes.has("bus_stop"):
		_place_bus_stops()
	if _meshes.has("litter_bin"):
		_place_bins()
	if _meshes.has("post_box"):
		_place_post_boxes()
	if _meshes.has("give_way"):
		_place_give_way()
	if _meshes.has("phone_box"):
		_place_phone_boxes()
	if _meshes.has("street_cabinet"):
		_place_cabinets()
	if _meshes.has("bench"):
		_place_benches()
	if _meshes.has("grit_bin"):
		_place_grit_bins()
	if _meshes.has("skip"):
		_place_skips()
	if _meshes.has("speed_camera"):
		_place_speed_cameras()
	if _meshes.has("bollard"):
		_place_bollards()
	if _meshes.has("lamp_box"):
		_place_lamp_boxes()
	if _meshes.has("milestone"):
		_place_milestones()
	if _meshes.has("chevron") and _meshes.has("chevron_l"):
		_place_chevrons()
	if _meshes.has("dog_bin"):
		_place_back_row("dog_bin", "db", DOGBIN_GAP, 0.3, 0.45, 131.0, 10.0)
	if _meshes.has("planter"):
		_place_back_row("planter", "pl", PLANTER_GAP, 0.85, 0.7, 141.0, 9.0)
	if _meshes.has("log_pile"):
		_place_log_piles()
	if _meshes.has("egg_stall"):
		_place_egg_stalls()
	if _meshes.has("war_memorial"):
		_place_memorials()
	if _meshes.has("pheasant"):
		_place_pheasants()
	for key in _chunks:
		var slot: String = str(key).split(":")[0]
		_add_chunk(slot, _chunks[key])
	print("Road props: ", counts, "  first at (km): ", where)

# --------------------------------------------------------------------------- helpers
static func _h(a: float, b := 0.0) -> float:
	return fposmod(sin(a * 12.9898 + b * 78.233) * 43758.5453, 1.0)

func _ground(x: float, z: float) -> float:
	var ij := Vector2i(int(floor(x / world.tile_size)), int(floor(z / world.tile_size)))
	if world.tile_exists(ij):
		world.load_tile_heights(ij)
	return world.height_at(x, z)

## Basis whose +Z points along `d` (flat), +Y up, scaled uniformly.
static func _facing(d: Vector3, sc: float) -> Basis:
	var z := Vector3(d.x, 0, d.z).normalized()
	var x := Vector3.UP.cross(z).normalized()
	return Basis(x * sc, Vector3.UP * sc, z * sc)

func _free_spot(s: float, p: Vector3) -> bool:
	if world.on_bridge(s) or world.in_turnaround(s) or world.in_flare(s):   # nor on a turning loop / roundabout or the lanes into one
		return false
	return not world.on_arms(world.arms_between(s - 8.0, s + 8.0), p.x, p.z)

var where := {}                   # slot -> route distances (km) of the first few placements, for testing

# On single track only these stay (WorldData.single_track); benches thinned to one in BENCH_SINGLE.
const SINGLE_TRACK_OK := ["bench", "log_pile", "egg_stall", "pheasant", "war_memorial", "dog_bin", "planter"]
const BENCH_SINGLE := 3

func _push(slot: String, key: String, xf: Transform3D, s := -1.0) -> void:
	if world.in_box(xf.origin.x, xf.origin.z, 0.5):
		return     # inside a junction box (its own kerbs, paint and signals)
	var single := world.single_track(s) if s >= 0.0 else world.single_track_xz(xf.origin.x, xf.origin.z)
	if single:
		if not slot in SINGLE_TRACK_OK:
			return     # no cones, drains, cameras, bus stops, road signs ... on a path or single-track lane
		if slot == "bench" and int(floor(_h(xf.origin.x, xf.origin.z) * BENCH_SINGLE)) != 0:
			return     # "maybe the odd bench"
	if not (world.owns_s(s) if s >= 0.0 else world.owns_xz(xf.origin.x, xf.origin.z)):
		return     # a journey section: the next / previous section draws this one
	var k := slot + ":" + key
	if not _chunks.has(k):
		_chunks[k] = []
		if s >= 0.0:
			if not where.has(slot):
				where[slot] = []
			if (where[slot] as Array).size() < 6:
				(where[slot] as Array).append(snappedf(s / 1000.0, 0.01))
	(_chunks[k] as Array).append(xf)
	counts[slot] = int(counts.get(slot, 0)) + 1

func _add_chunk(slot: String, xfs: Array) -> void:
	var m: Dictionary = _meshes[slot]
	var rng: Array = RANGES[slot]
	for lod in ["near", "far"]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = m[lod]
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		if lod == "near":
			mi.visibility_range_end = float(rng[0])
			mi.visibility_range_end_margin = 4.0
		else:
			mi.visibility_range_begin = float(rng[0])
			mi.visibility_range_end = float(rng[1])
			mi.visibility_range_end_margin = 20.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		var shadows: bool = slot != "drain" and lod == "near"
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)

# --------------------------------------------------------------------------- drains
## Height of the drain model's gutter surface (the half at -Z that lies on the road).
func _gutter_top() -> float:
	var mesh: Mesh = (_meshes["drain"] as Dictionary)["near"]
	var top := 0.0
	for si in mesh.get_surface_count():
		var vs: PackedVector3Array = mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
		for v in vs:
			if v.z < -0.08:
				top = maxf(top, v.y)
	return top

## Gully drains: the gutter on the road at the edge, the kerb section behind it, alternating sides.
func _place_drains() -> void:
	var gt := _gutter_top()
	var s := 9.0
	var k := 0
	while s < world.length - 5.0:
		var side := 1.0 if k % 2 == 0 else -1.0
		var zone := world.zone_at(s, side)
		var step := DRAIN_STEP_TOWN if zone == WorldData.ZONE_TOWN else DRAIN_STEP_ROAD
		# (HD-2D, 3 Dec 2026: in built-up streets the gratings are painted flush in the tarmac by road.gdshader
		# (`drains`); the gully model with its kerb stone stays only out of town. --model-drains: models everywhere.)
		var painted := zone == WorldData.ZONE_TOWN and not OS.get_cmdline_user_args().has("--model-drains")
		if zone != WorldData.ZONE_UPLAND and not painted:
			var pose := world.pose_at(s)
			var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
			var hw: float = pose["half_width"]
			var p: Vector3 = pose["pos"] + right * side * hw
			if _free_spot(s, p):
				p.y = (pose["pos"] as Vector3).y + 0.006 - gt
				_push("drain", str(int(s / CHUNK)), Transform3D(_facing(right * side, 1.0), p))
		k += 1
		s += step * (0.85 + 0.3 * _h(s, 3.0))

# --------------------------------------------------------------------------- cones
## Roadworks cone lines along one edge every kilometre or two, and the odd stray cone on a verge
## (some of them knocked over).
func _place_cones() -> void:
	var s := 300.0 + 500.0 * _h(1.0, 9.0)
	var n_cluster := 0
	while s < world.length - 60.0:
		var side := 1.0 if _h(s, 1.0) < 0.6 else -1.0
		# Never in the rider's way (owner, 20 Nov 2026: "move cones out of path of rider"): the riding
		# line (WorldData.prepare_line) swings up to LANE x hw + min(0.33 x hw, LINE_ROOM) out from the
		# centre; a line of cones on the rider's side needs 0.75 m clear of that, else it goes in the
		# other lane.
		var hw0: float = world.pose_at(s)["half_width"]
		var r_out0 := minf(clampf(0.33 * hw0, 0.0, WorldData.LINE_ROOM), maxf((1.0 - WorldData.LANE) * hw0 - WorldData.LINE_KERB_GAP, 0.0))
		var line_out := WorldData.LANE * hw0 + r_out0
		if side == world.lane_side and hw0 - 0.45 < line_out + 0.75:
			side = -side
		var n := 4 + int(_h(s, 2.0) * 5.0)
		var gap := 3.0 + _h(s, 4.0)
		var placed := 0
		for i in n:
			var si := s + i * gap
			var pose := world.pose_at(si)
			var fwd: Vector3 = pose["flat_forward"]
			var right := fwd.cross(Vector3.UP)
			var hw: float = pose["half_width"]
			var off := hw - 0.35 - 0.1 * _h(si, 5.0)
			var r_out := minf(clampf(0.33 * hw, 0.0, WorldData.LINE_ROOM), maxf((1.0 - WorldData.LANE) * hw - WorldData.LINE_KERB_GAP, 0.0))
			if side == world.lane_side and off < WorldData.LANE * hw + r_out + 0.75:
				continue                      # (the road narrows along the line: this one would be in the way)
			var p: Vector3 = pose["pos"] + right * side * off
			if not _free_spot(si, p):
				continue
			var b := _facing(fwd.rotated(Vector3.UP, _h(si, 6.0) * TAU), CONE_H)
			_push("cone", "c%d" % n_cluster, Transform3D(b, p + Vector3(0, 0.005, 0)), si)
			placed += 1
		if placed >= 4:
			_roadworks(s, s + (n - 1) * gap, side, n_cluster)
		# A stray cone on the verge after the line, now and then lying on its side.
		if placed > 0 and _h(s, 7.0) < 0.5:
			var sv := s + n * gap + 6.0 + 10.0 * _h(s, 8.0)
			var pose2 := world.pose_at(minf(sv, world.length))
			var fwd2: Vector3 = pose2["flat_forward"]
			var right2 := fwd2.cross(Vector3.UP)
			var p2: Vector3 = pose2["pos"] + right2 * side * (float(pose2["half_width"]) + 0.7)
			if _free_spot(sv, p2):
				p2.y = _ground(p2.x, p2.z)
				var b2 := _facing(fwd2, CONE_H)
				if _h(s, 10.0) < 0.4:
					b2 = Basis(fwd2.normalized(), PI * 0.5 * side) * b2   # knocked over, lying across the verge
					p2.y += 0.28 * CONE_H * 0.5
				_push("cone", "c%d" % n_cluster, Transform3D(b2, p2))
		n_cluster += 1
		s += 900.0 + 1300.0 * _h(s, 11.0)

# --------------------------------------------------------------------------- bus stops
## Shelters on town pavements every few hundred metres (open front and flag towards the road). None on
## rural verges any more (owner, 21 Nov 2026: "bus stops in rural areas are broken and sink, just remove
## them": on a sloping verge the shelter stood on one ground height and half of it sank into the bank).
## The whole bus bay (street_xings.gd paints 22 m before the shelter to 9 m after, either way round) and a
## little more, clear of every side road's mouth (either side of the road), junction box and break in the
## pavement (owner, 2 Dec 2026: "bus stop over junction"; only 3 m either side of the shelter was tested).
const BAY_CLEAR := 32.0
func _bay_clear(s: float, side: float) -> bool:
	var q := s - BAY_CLEAR
	while q <= s + BAY_CLEAR:
		if not world.pavement_at(clampf(q, 0.0, world.length), side):
			return false
		q += 3.0
	for arm in world.junction_arms:
		if absf(float(arm["s"]) - s) < BAY_CLEAR + float(arm["hw"]) + 3.0:
			return false
	for b in world.junction_boxes:
		if absf(float(b["s"]) - s) < float(b["r"]) + BAY_CLEAR:
			return false
	return true

func _place_bus_stops() -> void:
	var s := 120.0
	var last := -1e9
	var n := 0
	while s < world.length - 20.0:
		var side := 1.0 if n % 2 == 0 else -1.0
		var town := world.pavement_at(s, side) and world.pavement_at(s - 3.0, side) and world.pavement_at(s + 3.0, side)
		if town and s - last > 270.0 and Xings.clear_of(world, s, 8.0) and _bay_clear(s, side):
			var pose := world.pose_at(s)
			var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
			var hw: float = pose["half_width"]
			var p: Vector3 = pose["pos"] + right * side * (hw + 1.0 + world.verge_at(s, side))   # on the footway, behind any verge
			if _free_spot(s, p):
				p.y = (pose["pos"] as Vector3).y + WorldData.KERB_H
				var h := BUS_H_TOWN
				_push("bus_stop", "b%d" % n, Transform3D(_facing(-right * side, h), p), s)
				_stops.append({"s": s, "side": side, "p": p, "right": right, "fwd": pose["flat_forward"], "h": h})
				# street_xings.gd paints the bus stop bay on the road beside it
				var bays: Array = world.get_meta("bus_stops", [])
				bays.append({"s": s, "side": side})
				world.set_meta("bus_stops", bays)
				last = s
				n += 1
		s += 10.0

# --------------------------------------------------------------------------- litter bins
## A litter bin beside most bus shelters (two in three), just past one end of the shelter.
func _place_bins() -> void:
	var half := 0.9
	if _meshes.has("bus_stop"):
		half = 0.5 * ((_meshes["bus_stop"] as Dictionary)["near"] as Mesh).get_aabb().size.x
	for st in _stops:
		var s: float = st["s"]
		if _h(s, 31.0) > 0.67:
			continue
		var dir := 1.0 if _h(s, 32.0) < 0.5 else -1.0
		var p: Vector3 = (st["p"] as Vector3) + (st["fwd"] as Vector3) * dir * (half * float(st["h"]) + 0.65)
		var right: Vector3 = st["right"]
		var face := (-right * float(st["side"])).rotated(Vector3.UP, (_h(s, 33.0) - 0.5) * 0.5)
		_push("litter_bin", "l%d" % int(s / 200.0), Transform3D(_facing(face, BIN_H), p), s)

# --------------------------------------------------------------------------- post boxes
## Pillar post boxes on the pavement at side-road corners in towns and villages (a bit over half of
## them), just past the kerb's curve round the corner, at the back of the pavement, facing the road.
func _place_post_boxes() -> void:
	var n := 0
	for arm in world.junction_arms:
		if str(arm.get("kind", "road")) != "road":
			continue
		var sa := float(arm["s"])
		var side := 1.0 if float(arm.get("side", 1.0)) > 0.0 else -1.0
		if world.zone_at(sa, side) != WorldData.ZONE_TOWN or _h(sa, 41.0) > 0.75:
			continue
		var first := 1.0 if _h(sa, 42.0) < 0.5 else -1.0
		for dir: float in [first, -first]:
			var sp := sa + dir * (float(arm["hw"]) + 6.0 + 2.5)
			if sp < 2.0 or sp > world.length - 2.0 or not world.pavement_at(sp, side) or not Xings.clear_of(world, sp, 3.0):
				continue
			var busy := false
			for st in _stops:
				if float(st["side"]) == side and absf(float(st["s"]) - sp) < 12.0:
					busy = true
			if busy:
				continue
			var pose := world.pose_at(sp)
			var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
			var p: Vector3 = pose["pos"] + right * side * (float(pose["half_width"]) + world.verge_at(sp, side) + WorldData.PAVE_W - 0.55)
			p.y = (pose["pos"] as Vector3).y + WorldData.KERB_H
			_push("post_box", "p%d" % n, Transform3D(_facing(-right * side, POST_H), p), sp)
			_back.append([sp, side, 0.4])
			n += 1
			break

# --------------------------------------------------------------------------- give-way signs
## A give-way sign beside each side road, on the left of traffic coming out to the junction, just
## behind its give-way line, facing that traffic.
func _place_give_way() -> void:
	var cols := world.junction_cols
	var st := world.junction_stride
	var V := world.junction_verts
	var n := 0
	var signalled: Dictionary = Xings.plan(world)["signal_arms"]
	for ai in world.junction_arms.size():
		var arm: Dictionary = world.junction_arms[ai]
		if str(arm.get("kind", "road")) != "road" or signalled.has(ai):   # signals instead
			continue
		var rows := int(arm["rows"])
		var o := int(arm["offset"])
		if rows < 3 or (o + rows * cols) * st > V.size():
			continue
		var want := float(arm.get("gw_s", 4.0)) + 1.4
		# The row nearest the wanted distance along the arm, and its centre / outer columns.
		var best := 0
		var bd := 1e9
		for r in rows:
			var w := V[(o + r * cols) * st + 4]
			if absf(w - want) < bd:
				bd = absf(w - want)
				best = r
		best = clampi(best, 0, rows - 2)
		var cmin := 0
		var cmax := 0
		var cmid := 0
		for c in cols:
			var u := V[(o + best * cols + c) * st + 3]
			if u < V[(o + best * cols + cmin) * st + 3]:
				cmin = c
			if u > V[(o + best * cols + cmax) * st + 3]:
				cmax = c
			if absf(u) < absf(V[(o + best * cols + cmid) * st + 3]):
				cmid = c
		var at := func(r: int, c: int) -> Vector3:
			var b := (o + r * cols + c) * st
			return Vector3(V[b], V[b + 1], V[b + 2])
		var centre: Vector3 = at.call(best, cmid)
		var lat: Vector3 = ((at.call(best, cmax) as Vector3) - (at.call(best, cmin) as Vector3))
		lat.y = 0
		lat = lat.normalized()
		var out: Vector3 = (at.call(best + 1, cmid) as Vector3) - centre
		out.y = 0
		out = out.normalized()
		# Beside the tarmac's real edge at that row (the mouth flares wider than the street: at the
		# street's own half width the sign stood in the road), not centre + half width.
		var edge_c := cols - 2 if cmax == cols - 1 else 1
		var edge: Vector3 = at.call(best, edge_c)
		var reach := maxf(float(arm["hw"]), Vector2(edge.x - centre.x, edge.z - centre.z).length())
		var p := centre + lat * (reach + 0.85)
		p.y = _ground(p.x, p.z) - 0.05
		# Face towards traffic coming in along the arm, i.e. pointing out along it. The pixel sign (px_giveway, 5 Dec 2026)
		# has its face on model +Z (glTF front); the old Meshy sign had it on -Z, and this line still turned it that way, so
		# every sign showed its back to the traffic (owner, 6 Dec 2026: "give way signs point wrong way").
		var px_sign := DirAccess.dir_exists_absolute(Settings.assets_dir().path_join("models/give_way/px_giveway"))
		_push("give_way", "g%d" % n, Transform3D(_facing(out if px_sign else -out, SIGN_H), p), float(arm["s"]))
		n += 1

# --------------------------------------------------------------------------- pixel street furniture
## (5 Dec 2026) Red phone boxes, green street cabinets, benches, yellow grit bins and builders' skips, from the
## pixel-art models (PixelLab -> Meshy -> px_bake.py). Real size, so no height constants: scale 1.

## A stretch of town pavement s +- half (+1 m) that is free for something standing at its back: pavement all
## along, clear of crossings / signals, bridges, roundabouts, every dropped kerb (drives: the wheelie bins of
## hd_cars.gd stand just before them), side-road mouths, bus shelters and whatever else is already there.
func _back_free(s: float, side: float, half: float) -> bool:
	if s < half + 3.0 or s > world.length - half - 3.0:
		return false
	var q := s - half - 1.0
	while q <= s + half + 1.0:
		if not world.pavement_at(q, side):
			return false
		q += 1.0
	if world.on_bridge(s) or world.in_turnaround(s) or world.in_flare(s) or not Xings.clear_of(world, s, half + 5.0):
		return false
	for d in world.pave_drops(side):
		if s + half + 3.5 > float(d[0]) and s - half - 1.5 < float(d[1]):
			return false
	for a in world.junction_arms:
		if absf(float(a["s"]) - s) < float(a["hw"]) + half + 7.0:
			return false
	for b in world.junction_boxes:
		if absf(float(b["s"]) - s) < float(b["r"]) + half + 4.0:
			return false
	for st in _stops:
		if absf(float(st["s"]) - s) < half + 12.0 and float(st["side"]) == side:
			return false
	for b in _back:
		if float(b[1]) == side and absf(float(b[0]) - s) < half + float(b[2]) + 4.0:
			return false
	return true

## Standing at the back of the pavement (against the garden walls), front towards the road.
func _back_xf(s: float, side: float, depth: float, turn := 0.0) -> Transform3D:
	var pose := world.pose_at(s)
	var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
	var out := float(pose["half_width"]) + world.verge_at(s, side) + WorldData.PAVE_W - depth * 0.5 - 0.08
	var p: Vector3 = (pose["pos"] as Vector3) + right * side * out
	p.y = (pose["pos"] as Vector3).y + WorldData.KERB_H
	return Transform3D(_facing((-right * side).rotated(Vector3.UP, turn), 1.0), p)

## Red K6-style phone boxes: rare, one every 1.05-2.1 km of town street.
func _place_phone_boxes() -> void:
	var s := 150.0 + 500.0 * _h(5.0, 51.0)
	var last := -1e9
	var gap := PHONE_GAP
	while s < world.length - 10.0:
		var side := 1.0 if _h(s, 52.0) < 0.5 else -1.0
		if s - last > gap and _back_free(s, side, 0.55):
			_push("phone_box", "ph%d" % int(s / 500.0), _back_xf(s, side, 1.05), s)
			_back.append([s, side, 0.55])
			last = s
			gap = PHONE_GAP * (1.0 + _h(s, 53.0))
		s += 12.0

## Green street cabinets (broadband / telephone) at the back of town pavements, doors to the road.
func _place_cabinets() -> void:
	var s := 60.0 + 200.0 * _h(6.0, 61.0)
	var last := -1e9
	var gap := CABINET_GAP
	while s < world.length - 10.0:
		var side := 1.0 if _h(s, 62.0) < 0.5 else -1.0
		if s - last > gap and _back_free(s, side, 0.7):
			_push("street_cabinet", "sc%d" % int(s / 300.0), _back_xf(s, side, 0.58), s)
			_back.append([s, side, 0.7])
			last = s
			gap = CABINET_GAP * (1.0 + _h(s, 63.0))
		s += 9.0

## Benches: backed against the garden walls on town pavements, and a memorial bench on the verge at the top of
## most climbs (the view back down), on the far side of the road from the rider.
func _place_benches() -> void:
	var s := 100.0 + 300.0 * _h(7.0, 71.0)
	var last := -1e9
	var gap := BENCH_GAP
	while s < world.length - 10.0:
		var side := 1.0 if _h(s, 72.0) < 0.5 else -1.0
		if s - last > gap and _back_free(s, side, 0.8):
			_push("bench", "be%d" % int(s / 400.0), _back_xf(s, side, 0.78), s)
			_back.append([s, side, 0.8])
			last = s
			gap = BENCH_GAP * (1.0 + _h(s, 73.0))
		s += 11.0
	for c in world.climbs:
		var top := float(c["end"]) + 12.0
		if _h(top, 74.0) > 0.75:
			continue
		var side := -world.lane_side
		for k in 6:     # nudge on past field gates, side roads and the like
			var sb := top + k * 9.0
			if sb > world.length - 5.0 or world.pavement_at(sb, side):
				break
			var xf := _verge_xf(sb, side, 1.25, 0.78)
			if not xf.is_empty():
				_push("bench", "bc%d" % int(sb / 400.0), xf["xf"], sb)
				_clear_grass((xf["xf"] as Transform3D).origin, 1.3)
				if not where.has("climb_bench"):
					where["climb_bench"] = []
				(where["climb_bench"] as Array).append(snappedf(sb / 1000.0, 0.01))
				break

## Somewhere on the verge (no pavement) beside the road, `out` metres beyond the edge (the middle of the
## object), front to the road; the road ribbon's verge is level with the tarmac to about 1.5 m out. Empty if
## the spot is on a bridge, in a side road / track mouth, a roundabout or junction box, or under a pavement.
func _verge_xf(s: float, side: float, out: float, depth: float) -> Dictionary:
	if world.pavement_at(s, side) or world.zone_at(s, side) == WorldData.ZONE_TOWN:
		return {}
	var pose := world.pose_at(s)
	var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
	var p: Vector3 = (pose["pos"] as Vector3) + right * side * (float(pose["half_width"]) + out)
	if not _free_spot(s, p) or world.in_box(p.x, p.z, 2.0):
		return {}
	for a in world.junction_arms:
		if absf(float(a["s"]) - s) < float(a["hw"]) + 5.0:
			return {}
	# the verge where the back of it is: lower ground there (an embankment) would leave it hanging
	var back: Vector3 = p + right * side * depth * 0.5
	var gy := _ground(back.x, back.z)
	p.y = minf((pose["pos"] as Vector3).y - 0.02, maxf(gy, (pose["pos"] as Vector3).y - 0.3))
	return {"xf": Transform3D(_facing(-right * side, 1.0), p)}

## Keep the verge grass (hd_grass.gd) out of a circle round something standing on the verge, as if trodden / mown.
func _clear_grass(p: Vector3, r: float) -> void:
	var g: Dictionary = world.get_meta("grass_clear", {})
	for cx in range(floori((p.x - r) / 4.0), floori((p.x + r) / 4.0) + 1):
		for cz in range(floori((p.z - r) / 4.0), floori((p.z + r) / 4.0) + 1):
			var k := Vector2i(cx, cz)
			if not g.has(k):
				g[k] = []
			(g[k] as Array).append([p.x, p.z, r])
	world.set_meta("grass_clear", g)

## Yellow grit bins where the road is steep: on the verge out of town, at the back of the pavement in town.
func _place_grit_bins() -> void:
	var s := 40.0
	var last := -1e9
	var gap := GRIT_GAP
	while s < world.length - 10.0:
		var g := absf(world.grade_at(s))
		if s - last > gap and g >= GRIT_GRADE and absf(world.grade_at(s - 30.0)) >= GRIT_GRADE * 0.7:
			var side := 1.0 if _h(s, 81.0) < 0.5 else -1.0
			var done := false
			for sd: float in [side, -side]:
				if world.pavement_at(s, sd):
					if _back_free(s, sd, 0.5):
						_push("grit_bin", "gb%d" % int(s / 400.0), _back_xf(s, sd, 0.72, (_h(s, 82.0) - 0.5) * 0.3), s)
						_back.append([s, sd, 0.5])
						done = true
				else:
					var xf := _verge_xf(s, sd, 0.85, 0.72)
					if not xf.is_empty():
						_push("grit_bin", "gb%d" % int(s / 400.0), xf["xf"], s)
						_clear_grass((xf["xf"] as Transform3D).origin, 1.0)
						if not where.has("verge_grit"):
							where["verge_grit"] = []
						(where["verge_grit"] as Array).append(snappedf(s / 1000.0, 0.01))
						done = true
				if done:
					break
			if done:
				last = s
				gap = GRIT_GAP * (1.0 + 0.8 * _h(s, 83.0))
		s += 8.0

## A builder's skip on some of the drives hd_cars.gd leaves without a car (the same hash: a car goes on a drive
## when hash(int(s x 10) x 31 + side x 7) % 1000 / 1000 <= its SHARE 0.6), long side along the drive.
const CARS_SHARE := 0.6
func _place_skips() -> void:
	var n := 0
	for side: float in [-1.0, 1.0]:
		for d in world.pave_drops(side):
			if int(d[2]) != 1:
				continue
			var s: float = (float(d[0]) + float(d[1])) * 0.5
			var h := hash(int(s * 10.0) * 31 + int(side) * 7)
			if float(h % 1000) / 1000.0 <= CARS_SHARE or world.on_bridge(s) or _h(s, 91.0 + side) > SKIP_SHARE:
				continue
			if float(d[1]) - float(d[0]) < 2.4:
				continue     # a narrow drive: no room for a skip
			var pose := world.pose_at(s)
			var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
			var out := float(pose["half_width"]) + WorldData.PAVE_W + world.verge_at(s, side) + 0.6 + 1.65
			var p: Vector3 = (pose["pos"] as Vector3) + right * side * out
			p.y = _ground(p.x, p.z) + 0.02
			# model +X (its long side) along the drive, away from the road
			var x := right * side
			var b := Basis(x, Vector3.UP, x.cross(Vector3.UP)).rotated(Vector3.UP, (_h(s, 92.0) - 0.5) * 0.12)
			_push("skip", "sk%d" % n, Transform3D(b, p), s)
			n += 1

## Yellow roadside speed cameras on the rider's side of the wider roads (half width >= 3 m), facing the traffic
## coming towards them (the rider): on the verge out of town, at the back of the pavement in town; straight road only.
func _place_speed_cameras() -> void:
	var s := 400.0 + 1500.0 * _h(8.0, 101.0)
	var last := -1e9
	var gap := SPEEDCAM_GAP
	var side := world.lane_side
	while s < world.length - 50.0:
		var pose := world.pose_at(s)
		if s - last > gap and float(pose["half_width"]) >= 3.0:
			var f0: Vector3 = world.pose_at(s - 40.0)["flat_forward"]
			var f1: Vector3 = pose["flat_forward"]
			if f0.angle_to(f1) < 0.12:       # (about 7 degrees over 40 m: seen from far off, as they are put)
				var toward := -f1                # the camera's front to the approaching rider, a little turned to the road
				var right := f1.cross(Vector3.UP)
				var face := (toward + (-right * side) * 0.25).normalized()
				var placed := false
				if world.pavement_at(s, side):
					if _back_free(s, side, 0.5):
						var xf := _back_xf(s, side, 0.6)
						_push("speed_camera", "cam%d" % int(s / 1000.0), Transform3D(_facing(face, 1.0), xf.origin), s)
						_back.append([s, side, 0.5])
						placed = true
				else:
					var vx := _verge_xf(s, side, 1.0, 0.6)
					if not vx.is_empty():
						_push("speed_camera", "cam%d" % int(s / 1000.0), Transform3D(_facing(face, 1.0), (vx["xf"] as Transform3D).origin), s)
						_clear_grass((vx["xf"] as Transform3D).origin, 0.8)
						placed = true
				if placed:
					last = s
					gap = SPEEDCAM_GAP * (1.0 + _h(s, 102.0))
		s += 20.0

# --------------------------------------------------------------------------- batch 3 (5 Dec 2026)
## The edge of whatever stands beside the road at s on `side`: on the pavement just behind the kerb, or on the
## verge `out` m beyond the tarmac. {"p": Vector3, "right": Vector3, "pave": bool}, or {} where neither will do.
func _edge_spot(s: float, side: float, out: float) -> Dictionary:
	var pose := world.pose_at(s)
	var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
	if world.pavement_at(s, side):
		var p: Vector3 = (pose["pos"] as Vector3) + right * side * (float(pose["half_width"]) + world.verge_at(s, side) + 0.45)
		p.y = (pose["pos"] as Vector3).y + WorldData.KERB_H
		if world.drop_kind_at(s, side, 0.6) != 0:
			return {}
		return {"p": p, "right": right, "pave": true}
	var vx := _verge_xf(s, side, out, 0.6)
	if vx.is_empty():
		return {}
	return {"p": (vx["xf"] as Transform3D).origin, "right": right, "pave": false}

## Roadworks round a line of cones: two red-and-white barriers end to end just off the road behind the middle of
## the line (fencing off a dig in the verge or footway), and on half the longer lines a pair of temporary traffic
## lights, one before the works on the rider's side facing the rider, one after them on the far side facing back.
func _roadworks(s0: float, s1: float, side: float, key: int) -> void:
	var sm := (s0 + s1) * 0.5
	if _meshes.has("road_barrier"):
		for k: float in [-0.85, 0.85]:
			var e := _edge_spot(sm + k, side, 0.7)
			if e.is_empty() or not _free_spot(sm + k, e["p"]):
				continue
			var face: Vector3 = -(e["right"] as Vector3) * side
			_push("road_barrier", "rb%d" % key, Transform3D(_facing(face, 1.0), e["p"]), sm)
			if not e["pave"]:
				_clear_grass(e["p"], 1.0)
	if _meshes.has("temp_signal") and s1 - s0 >= 12.0 and _h(s0, 111.0) < SIGNAL_SHARE:
		for end: Array in [[s0 - 9.0, world.lane_side, -1.0], [s1 + 9.0, -world.lane_side, 1.0]]:
			var se: float = end[0]
			if se < 5.0 or se > world.length - 5.0:
				continue
			var e := _edge_spot(se, float(end[1]), 0.8)
			if e.is_empty() or not _free_spot(se, e["p"]):
				continue
			var f: Vector3 = world.pose_at(se)["flat_forward"]
			_push("temp_signal", "ts%d" % key, Transform3D(_facing(f * float(end[2]), 1.0), e["p"]), se)
			if not e["pave"]:
				_clear_grass(e["p"], 0.9)
	# the "road works" warning sign ahead of the line for traffic each way, on its own side's edge, facing it
	if _meshes.has("rw_sign"):
		for end: Array in [[s0 - RWSIGN_AHEAD, world.lane_side, -1.0], [s1 + RWSIGN_AHEAD, -world.lane_side, 1.0]]:
			for k in 4:
				var se: float = float(end[0]) + float(end[2]) * 3.0 * k
				if se < 5.0 or se > world.length - 5.0:
					break
				var e := _edge_spot(se, float(end[1]), 0.55)
				if e.is_empty() or not _free_spot(se, e["p"]):
					continue
				var f: Vector3 = world.pose_at(se)["flat_forward"]
				_push("rw_sign", "rw%d" % key, Transform3D(_facing(f * float(end[2]), 1.0), e["p"]), se)
				if not e["pave"]:
					_clear_grass(e["p"], 0.8)
				break

## Black bollards: a short row of 2-4 along the kerb just past the corner of some town side roads.
func _place_bollards() -> void:
	var n := 0
	for arm in world.junction_arms:
		if str(arm.get("kind", "road")) != "road":
			continue
		var sa := float(arm["s"])
		var side := 1.0 if float(arm.get("side", 1.0)) > 0.0 else -1.0
		if world.zone_at(sa, side) != WorldData.ZONE_TOWN or _h(sa, 81.0) > BOLLARD_SHARE:
			continue
		var dir := 1.0 if _h(sa, 82.0) < 0.5 else -1.0
		var cnt := 2 + int(_h(sa, 83.0) * 3.0)
		var row: Array[Transform3D] = []
		for k in cnt:
			var sb := sa + dir * (float(arm["hw"]) + 6.0 + 1.2 * k)
			if sb < 2.0 or sb > world.length - 2.0 or not world.pavement_at(sb, side) or not Xings.clear_of(world, sb, 2.0) \
					or world.drop_kind_at(sb, side, 0.5) != 0:
				break
			var pose := world.pose_at(sb)
			var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
			var p: Vector3 = (pose["pos"] as Vector3) + right * side * (float(pose["half_width"]) + world.verge_at(sb, side) + 0.4)
			p.y = (pose["pos"] as Vector3).y + WorldData.KERB_H
			row.append(Transform3D(_facing(-right * side, 1.0), p))
		if row.size() >= 2:
			for xf in row:
				_push("bollard", "bo%d" % n, xf, sa)
			n += 1

## Lamp-box post boxes (a small red box on a pole) beside the mouth of some rural side roads, facing the road.
func _place_lamp_boxes() -> void:
	var last := -1e9
	for arm in world.junction_arms:
		var sa := float(arm["s"])
		var side := 1.0 if float(arm.get("side", 1.0)) > 0.0 else -1.0
		if sa - last < LAMPBOX_GAP or _h(sa, 84.0) > LAMPBOX_SHARE:
			continue
		var dir := 1.0 if _h(sa, 85.0) < 0.5 else -1.0
		for k in 4:
			var sp := sa + dir * (float(arm["hw"]) + 6.0 + 2.0 * k)
			if sp < 5.0 or sp > world.length - 5.0:
				break
			var vx := _verge_xf(sp, side, 0.9, 0.7)
			if vx.is_empty():
				continue
			_push("lamp_box", "lb%d" % int(sp / 1000.0), vx["xf"], sp)
			_clear_grass((vx["xf"] as Transform3D).origin, 0.7)
			last = sa
			break

## Old stone milestones on rural verges, one a mile on the rider's side where there is room (nudged on up to 40 m).
func _place_milestones() -> void:
	var side := world.lane_side
	var m := MILE * (0.4 + 0.5 * _h(9.0, 121.0))
	while m < world.length - 20.0:
		for k in 6:
			var sm := m + k * 8.0
			if sm > world.length - 5.0:
				break
			var vx := _verge_xf(sm, side, 0.7, 0.4)
			if vx.is_empty():
				continue
			var xf: Transform3D = vx["xf"]
			xf.basis = xf.basis.rotated(Vector3.UP, (_h(sm, 122.0) - 0.5) * 0.5)
			xf.origin.y -= 0.04
			_push("milestone", "ms%d" % int(sm / 2000.0), xf, sm)
			_clear_grass(xf.origin, 0.6)
			break
		m += MILE

## Black-and-white chevron boards on the outside of sharp bends out of town, one for each way: the one seen by the
## rider points the way the road turns for them, the one facing back points the other way (the mirror model).
func _place_chevrons() -> void:
	var s := 40.0
	var n := 0
	while s < world.length - 40.0:
		var fa: Vector3 = world.pose_at(s - 25.0)["flat_forward"]
		var fb: Vector3 = world.pose_at(s + 25.0)["flat_forward"]
		var turn := fa.angle_to(fb)
		if turn < CHEVRON_TURN or float(world.pose_at(s)["half_width"]) < 2.5:    # (not on single-track lanes)
			s += 5.0
			continue
		# the sharpest point of this bend
		var apex := s
		var best := turn
		var q := s + 5.0
		while q < minf(s + 80.0, world.length - 30.0):
			var t2: float = (world.pose_at(q - 25.0)["flat_forward"] as Vector3).angle_to(world.pose_at(q + 25.0)["flat_forward"])
			if t2 < CHEVRON_TURN * 0.8:
				break
			if t2 > best:
				best = t2
				apex = q
			q += 5.0
		s = q + 30.0
		# not a turn at a junction (side roads, junction boxes, roundabouts) and not in town
		var junction := world.in_turnaround(apex, 30.0)
		for a in world.junction_arms:
			if absf(float(a["s"]) - apex) < 30.0:
				junction = true
		for b in world.junction_boxes:
			if absf(float(b["s"]) - apex) < float(b["r"]) + 25.0:
				junction = true
		var f0: Vector3 = world.pose_at(apex - 25.0)["flat_forward"]
		var f1: Vector3 = world.pose_at(apex + 25.0)["flat_forward"]
		var outside := 1.0 if f0.cross(f1).y > 0.0 else -1.0      # (cross.y < 0: turning right, outside on the left)
		if junction or world.zone_at(apex, outside) == WorldData.ZONE_TOWN:
			continue
		var right_turn := outside < 0.0
		var spots: Array = [[apex + 3.0, -f0, right_turn], [apex - 3.0, f1, not right_turn]]
		if best > CHEVRON_TURN * 1.6:    # a very sharp bend: another pair further round each way
			spots.append([apex + 16.0, -(world.pose_at(apex - 5.0)["flat_forward"] as Vector3), right_turn])
			spots.append([apex - 16.0, world.pose_at(apex + 5.0)["flat_forward"], not right_turn])
		for sp: Array in spots:
			var vx := _verge_xf(float(sp[0]), outside, 1.5, 0.3)
			if vx.is_empty():
				continue
			var o: Vector3 = (vx["xf"] as Transform3D).origin
			o.y -= 0.05
			_push("chevron" if sp[2] else "chevron_l", "ch%d" % n, Transform3D(_facing(sp[1], CHEVRON_K), o), apex)
			_clear_grass(o, 1.0)
		n += 1

# --------------------------------------------------------------------------- batch 4 (5 Dec 2026)
## Something small at the back of town pavements every `gap`..2 x gap metres (half = half its length along the road,
## depth = how deep it is), clear of everything else there (_back_free).
func _place_back_row(slot: String, key: String, gap0: float, half: float, depth: float, seed: float, step: float) -> void:
	var s := 50.0 + 300.0 * _h(seed, 1.0)
	var last := -1e9
	var gap := gap0
	while s < world.length - 10.0:
		var side := 1.0 if _h(s, seed + 1.0) < 0.5 else -1.0
		if s - last > gap and _back_free(s, side, half):
			_push(slot, key + "%d" % int(s / 400.0), _back_xf(s, side, depth, (_h(s, seed + 2.0) - 0.5) * 0.1), s)
			_back.append([s, side, half])
			last = s
			gap = gap0 * (1.0 + _h(s, seed + 3.0))
		s += step

## Stacked logs on the verge where the road runs through woods (the forestry's cut, waiting by the road), long side
## along the road.
func _place_log_piles() -> void:
	var s := 200.0 + 600.0 * _h(10.0, 151.0)
	var last := -1e9
	var gap := LOGPILE_GAP
	while s < world.length - 20.0:
		var side := 1.0 if _h(s, 152.0) < 0.5 else -1.0
		if s - last > gap and world.zone_at(s, side) == WorldData.ZONE_FOREST and world.zone_at(s - 15.0, side) == WorldData.ZONE_FOREST 				and world.zone_at(s + 15.0, side) == WorldData.ZONE_FOREST:
			var vx := _verge_xf(s, side, 1.8, 1.2)
			if not vx.is_empty():
				var xf: Transform3D = vx["xf"]
				xf.basis = xf.basis.rotated(Vector3.UP, (_h(s, 153.0) - 0.5) * 0.16)
				_push("log_pile", "lg%d" % int(s / 1000.0), xf, s)
				_clear_grass(xf.origin, 1.7)
				last = s
				gap = LOGPILE_GAP * (1.0 + 1.4 * _h(s, 154.0))
				# a conifer plantation (hd_forestry.gd) is worked: timber waits by the road far more often
				if preload("res://scripts/hd_forestry.gd").plantation_at(world, s, side):
					gap *= 0.3
		s += 15.0

## An egg / honesty stall on the verge just beside some farm-track mouths out in the country, facing the road.
func _place_egg_stalls() -> void:
	var last := -1e9
	for arm in world.junction_arms:
		if str(arm.get("kind", "road")) != "access":
			continue
		var sa := float(arm["s"])
		var side := 1.0 if float(arm.get("side", 1.0)) > 0.0 else -1.0
		if sa - last < EGGSTALL_GAP or _h(sa, 161.0) > EGGSTALL_SHARE or not (world.zone_at(sa, side) in [WorldData.ZONE_RURAL, WorldData.ZONE_UPLAND]):
			continue
		var dir := 1.0 if _h(sa, 162.0) < 0.5 else -1.0
		for k in 6:
			var sp := sa + dir * (float(arm["hw"]) + 5.5 + 1.5 * k)
			if sp < 5.0 or sp > world.length - 5.0 or not (world.zone_at(sp, side) in [WorldData.ZONE_RURAL, WorldData.ZONE_UPLAND]):
				break
			var vx := _verge_xf(sp, side, 1.25, 1.3)
			if vx.is_empty():
				continue
			var xf: Transform3D = vx["xf"]
			xf.basis = xf.basis.rotated(Vector3.UP, (_h(sp, 163.0) - 0.5) * 0.2)
			_push("egg_stall", "es%d" % int(sp / 2000.0), xf, sp)
			_clear_grass(xf.origin, 1.3)
			last = sa
			break

## Pheasants on country and woodland verges: usually a lone cock, now and then two or three a few metres apart, each
## turned any way (pecking about) on the short grass near the tarmac (further out the verge grass hides them), the
## grass trodden down round them, and never right beside another verge prop (one stood hidden behind a milestone).
const VERGE_SLOTS := ["milestone", "grit_bin", "lamp_box", "log_pile", "egg_stall", "chevron", "chevron_l", "cone",
	"road_barrier", "temp_signal", "speed_camera", "rw_sign", "war_memorial"]
func _place_pheasants() -> void:
	var taken: Array = []
	for key in _chunks:
		if str(key).split(":")[0] in VERGE_SLOTS:
			for xf in _chunks[key]:
				taken.append((xf as Transform3D).origin)
	var s := 150.0 + 500.0 * _h(11.0, 171.0)
	while s < world.length - 20.0:
		var side := 1.0 if _h(s, 172.0) < 0.5 else -1.0
		var z := world.zone_at(s, side)
		var placed := false
		if z == WorldData.ZONE_RURAL or z == WorldData.ZONE_FOREST:
			var hn := _h(s, 173.0)
			var n := 1 if hn < 0.7 else (2 if hn < 0.92 else 3)
			for i in n:
				var sp := s + i * (1.5 + 2.5 * _h(s + i, 174.0))
				var vx := _verge_xf(sp, side, 0.3 + 0.5 * _h(sp, 175.0), 0.4)
				if vx.is_empty():
					continue
				var xf: Transform3D = vx["xf"]
				var clear := true
				for q in taken:
					if (q as Vector3).distance_squared_to(xf.origin) < 16.0:
						clear = false
						break
				if not clear:
					continue
				var k := 0.9 + 0.2 * _h(sp, 176.0)
				xf.basis = Basis(Vector3.UP, TAU * _h(sp, 177.0)).scaled(Vector3(k, k, k))
				xf.origin.y += 0.01
				_push("pheasant", "ph%d" % int(sp / 1000.0), xf, sp)
				_clear_grass(xf.origin, 0.7)
				taken.append(xf.origin)
				placed = true
		s += (PHEASANT_GAP * (1.0 + 1.2 * _h(s, 178.0))) if placed else 60.0

## Built-up stretches short enough to be villages: runs of pavement (either side) with gaps under 60 m joined.
func _villages() -> Array:
	var runs: Array = []
	var a := -1.0
	var last := -1e9
	var q := 0.0
	while q < world.length:
		if world.pavement_at(q, 1.0) or world.pavement_at(q, -1.0):
			if a < 0.0 or q - last > 60.0:
				if a >= 0.0:
					runs.append([a, last])
				a = q
			last = q
		q += 10.0
	if a >= 0.0:
		runs.append([a, last])
	return runs.filter(func(r): return float(r[1]) - float(r[0]) >= 60.0 and float(r[1]) - float(r[0]) <= VILLAGE_MAX)

## A stone war memorial for each village, on the grass verge just outside one end of it (the end and side from a hash),
## the grass mown round it.
func _place_memorials() -> void:
	for v in _villages():
		var v0 := float(v[0])
		var v1 := float(v[1])
		var first := 1.0 if _h(v0, 181.0) < 0.5 else -1.0
		var done := false
		for end: float in [first, -first]:
			var base := v1 if end > 0.0 else v0
			var sdf := 1.0 if _h(v0 + end, 182.0) < 0.5 else -1.0
			for sd: float in [sdf, -sdf]:
				for k in 8:
					var sp := base + end * (18.0 + 6.0 * k)
					if sp < 5.0 or sp > world.length - 5.0:
						break
					var vx := _verge_xf(sp, sd, 2.3, 2.0)
					if vx.is_empty():
						continue
					var xf: Transform3D = vx["xf"]
					xf.origin.y -= 0.05
					_push("war_memorial", "wm%d" % int(sp / 2000.0), xf, sp)
					_clear_grass(xf.origin, 2.2)
					done = true
					break
				if done:
					break
			if done:
				break
