extends Node3D
## Crash barriers where the road has a sudden drop beside it (owner, 2 Dec 2026, with a reference picture
## of a lane on a hillside: square timber posts and a rail along the verge above the drop: "add crash
## barriers to roads that have sudden drop offs").
##
## Along the route, each side: wherever the ground falls away from the road - more than DROP_NEAR below it
## 6 m beyond the edge, more than DROP_12 12 m out and still falling there - the stretch gets a barrier BARRIER_OFF beyond the edge - square timber
## posts every POST_STEP m and a W-section rail, its ends sloping down into the ground. Short gaps are
## bridged, short runs dropped. Never in towns (pavements), on bridges (their parapets), across side roads'
## mouths, at junction boxes, roundabouts / turning loops, or beside a second pass over the road.
## Built once per world at load; chunked MeshInstances with a visibility range.

const DROP_NEAR := 1.2      # m below the road 6 m out from the edge ...
const DROP_FAR := 2.2       # (unused)
const DROP_12 := 4.0        # m below the road 12 m out, the ground still falling there
const BARRIER_OFF := 0.75   # m from the road edge to the face of the rail
const POST_STEP := 2.0      # m between posts
const RAIL_Y := 0.62        # m: middle of the rail above the road
const RAIL_H := 0.32        # m: rail height
const POST_TOP := 0.80      # m: post top above the road
const POST_W := 0.14        # m: square timber post
const MIN_RUN := 18.0       # m: shorter drops get no barrier
const JOIN_GAP := 12.0      # m: gaps shorter than this are bridged
const END_RAMP := 4.0       # m: the rail slopes down into the ground over this at each end
const CHUNK := 160.0        # m of barrier per mesh
const VIS := 700.0          # m visibility range

const TIMBER := Color(0.36, 0.26, 0.17)
const RAIL := Color(0.47, 0.41, 0.33)        # weathered steel, warm like the reference picture
const RAIL_DARK := Color(0.29, 0.25, 0.20)

var runs_log: Array = []

func build(world: WorldData, lib: MeshLib, tex: SharedTextures) -> void:
	for c in get_children():
		c.queue_free()
	runs_log.clear()
	if world == null or world.route_n < 4:
		return
	var post_mat: Material = lib._props(0, TIMBER, tex)
	var rail_mat: Material = lib._props(0, RAIL, tex)
	var dark_mat: Material = lib._props(0, RAIL_DARK, tex)
	var total := 0.0
	for side: float in [-1.0, 1.0]:
		for run in _runs(world, side):
			var r: Vector2 = run
			# a journey section: only the part on its own stretch (the run's real ends keep their end pieces)
			var ra := maxf(r.x, world.own_lo)
			var rb := minf(r.y, world.own_hi)
			if rb - ra < 0.5:
				continue
			total += rb - ra
			runs_log.append("%s %.2f-%.2f" % ["L" if side < 0.0 else "R", ra / 1000.0, rb / 1000.0])
			var a := ra
			while a < rb - 0.5:
				var b := minf(a + CHUNK, rb)
				_mesh(world, side, a, b, a <= r.x + 0.01, b >= r.y - 0.01, post_mat, rail_mat, dark_mat)
				a = b
	print("Crash barriers: %d runs, %.0f m (%s)" % [runs_log.size(), total, ", ".join(runs_log)])

## Stretches [s0, s1] of route distance on one side where a barrier goes.
func _runs(world: WorldData, side: float) -> Array:
	var n := world.route_n
	var st := WorldData.ROUTE_STRIDE
	var R := world.route
	var flag := PackedByteArray()
	flag.resize(n)
	var arms: Array = world.junction_arms
	for i in n:
		var b := i * st
		var s := R[b + 7]
		if R[b + 6] > 0.5:
			continue                                       # a second pass: the first one has it
		if world.pavement_at(s, side) or world.on_bridge(s) or world.bridge_weight(s, 10.0) > 0.0 \
				or world.in_turnaround(s, 15.0) or world.in_flare(s) \
				or (not world.roundabouts.is_empty() and world.in_roundabout_stretch(s, 10.0)):
			continue
		var pose := world.pose_at(s)
		var p: Vector3 = pose["pos"]
		var out: Vector3 = ((pose["flat_forward"] as Vector3).cross(Vector3.UP) * side).normalized()
		var hw := float(pose["half_width"])
		if world.in_box(p.x + out.x * (hw + 2.0), p.z + out.z * (hw + 2.0), 6.0):
			continue
		var y := p.y
		var g1 := world.height_at(p.x + out.x * (hw + 3.5), p.z + out.z * (hw + 3.5))
		var g2 := world.height_at(p.x + out.x * (hw + 6.0), p.z + out.z * (hw + 6.0))
		var g3 := world.height_at(p.x + out.x * (hw + 12.0), p.z + out.z * (hw + 12.0))
		# a real fall away from the road: still going down 12 m out and well below the road there (the
		# ground right at the verge sits ~1.2 m under the road everywhere - the road's own bank - and a
		# dip that rises again is a ditch or a cutting, not a drop)
		# (the builder levels a shelf ~4 m wide beside the road, so the fall shows from 6 m out)
		if y - g2 > DROP_NEAR and y - g3 > DROP_12 and g3 < g2 - 0.3 and g2 < g1 + 0.2:
			flag[i] = 1
		var probe := OS.get_environment("VELOSCAPE_BARRIER_PROBE")
		if probe != "" and absf(s - float(probe)) < 1.0:
			var g0 := world.height_at(p.x + out.x * (hw + 0.8), p.z + out.z * (hw + 0.8))
			print("BARRIER_PROBE s %.0f side %.0f road %.2f ground +0.8 %.2f +3.5 %.2f +6 %.2f +12 %.2f" % [s, side, y, g0, g1, g2, g3])
	# side roads' mouths on this side keep a gap
	for arm in arms:
		if float(arm.get("side", 0.0)) != side:
			continue
		var sa := float(arm["s"])
		var reach := float(arm["hw"]) + 6.0
		for i in range(maxi(0, int((sa - reach) / world.spacing)), mini(n, int((sa + reach) / world.spacing) + 1)):
			flag[i] = 0
	# runs: bridge short gaps, drop short runs
	var raw: Array = []
	var i0 := -1
	for i in n + 1:
		var on := i < n and flag[i] == 1
		if on and i0 < 0:
			i0 = i
		elif not on and i0 >= 0:
			raw.append(Vector2(i0 * world.spacing, (i - 1) * world.spacing))
			i0 = -1
	var merged: Array = []
	for r in raw:
		var rv: Vector2 = r
		if not merged.is_empty() and rv.x - (merged[-1] as Vector2).y < JOIN_GAP and not _mouth_between(world, side, (merged[-1] as Vector2).y, rv.x):
			merged[-1] = Vector2((merged[-1] as Vector2).x, rv.y)
		else:
			merged.append(rv)
	var out: Array = []
	for r in merged:
		var rv: Vector2 = r
		if rv.y - rv.x >= MIN_RUN:
			out.append(Vector2(maxf(rv.x - 4.0, 0.0), minf(rv.y + 4.0, world.length)))
	return out

func _mouth_between(world: WorldData, side: float, a: float, b: float) -> bool:
	for arm in world.junction_arms:
		if float(arm.get("side", 0.0)) == side and float(arm["s"]) > a - 8.0 and float(arm["s"]) < b + 8.0:
			return true
	return false

## One chunk of barrier from s = a to b: posts and the rail (a W section: two ridges and a groove).
func _mesh(world: WorldData, side: float, a: float, b: float, start_end: bool, finish_end: bool,
		post_mat: Material, rail_mat: Material, dark_mat: Material) -> void:
	var sp := SurfaceTool.new()
	sp.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sr := SurfaceTool.new()
	sr.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sd := SurfaceTool.new()
	sd.begin(Mesh.PRIMITIVE_TRIANGLES)
	var run_a := a
	var run_b := b
	# the rail's profile across its face (offset out from the face, height from its middle): a W beam
	var prof := [Vector2(0.0, -0.5), Vector2(0.06, -0.3), Vector2(0.0, -0.08), Vector2(0.0, 0.08), Vector2(0.06, 0.3), Vector2(0.0, 0.5)]
	var prev: Array = []
	var q := a
	var step := 1.0
	while q <= b + 0.001:
		var f := _frame(world, side, q)
		var ramp := 1.0
		if start_end:
			ramp = minf(ramp, clampf((q - run_a) / END_RAMP, 0.0, 1.0))
		if finish_end:
			ramp = minf(ramp, clampf((run_b - q) / END_RAMP, 0.0, 1.0))
		var base: Vector3 = f["face"]
		var gy := float(f["ground"])
		var mid_y := lerpf(gy + 0.05, float(f["road_y"]) + RAIL_Y, ramp)
		var ring: Array = []
		for pp: Vector2 in prof:
			var v: Vector2 = pp
			ring.append(base + (f["out"] as Vector3) * (-v.x) + Vector3(0, mid_y + v.y * RAIL_H, 0))
		if not prev.is_empty():
			for k in prof.size() - 1:
				var p0: Vector3 = prev[k]
				var p1: Vector3 = ring[k]
				var p2: Vector3 = ring[k + 1]
				var p3: Vector3 = prev[k + 1]
				var nrm := -(f["out"] as Vector3)
				var st_k: SurfaceTool = sd if k == 2 else sr
				MeshLib._quad(st_k, p0, p1, p2, p3, nrm)
				MeshLib._quad(sd, p3, p2, p1, p0, f["out"])     # back of the rail
		prev = ring
		q += step
	# posts
	var pq := ceilf(a / POST_STEP) * POST_STEP
	while pq <= b + 0.001:
		var f := _frame(world, side, pq)
		var ramp := 1.0
		if start_end:
			ramp = minf(ramp, clampf((pq - run_a) / END_RAMP, 0.0, 1.0))
		if finish_end:
			ramp = minf(ramp, clampf((run_b - pq) / END_RAMP, 0.0, 1.0))
		if ramp > 0.35:
			var c: Vector3 = (f["face"] as Vector3) + (f["out"] as Vector3) * (0.07 + POST_W * 0.5)
			var top := float(f["road_y"]) + POST_TOP * clampf(ramp * 1.2, 0.0, 1.0)
			var foot := minf(float(f["ground"]), float(f["road_y"])) - 0.25
			var fw: Vector3 = f["fwd"]
			var ou: Vector3 = f["out"]
			_post(sp, c, foot, top, fw, ou)
		pq += POST_STEP
	for pair in [[sp, post_mat], [sr, rail_mat], [sd, dark_mat]]:
		var stv: SurfaceTool = pair[0]
		var mesh := stv.commit()
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = pair[1]
		mi.visibility_range_end = VIS
		add_child(mi)

func _post(st: SurfaceTool, c: Vector3, foot: float, top: float, fw: Vector3, ou: Vector3) -> void:
	var h := POST_W * 0.5
	var corners := [fw * h + ou * h, -fw * h + ou * h, -fw * h - ou * h, fw * h - ou * h]
	for k in 4:
		var a: Vector3 = corners[k]
		var b: Vector3 = corners[(k + 1) % 4]
		var n := ((a + b) * 0.5).normalized()
		MeshLib._quad(st, Vector3(c.x + a.x, foot, c.z + a.z), Vector3(c.x + b.x, foot, c.z + b.z),
			Vector3(c.x + b.x, top, c.z + b.z), Vector3(c.x + a.x, top, c.z + a.z), n)
	MeshLib._quad(st, Vector3(c.x + corners[0].x, top, c.z + corners[0].z), Vector3(c.x + corners[1].x, top, c.z + corners[1].z),
		Vector3(c.x + corners[2].x, top, c.z + corners[2].z), Vector3(c.x + corners[3].x, top, c.z + corners[3].z), Vector3.UP)

## At route distance q on `side`: the rail face position on the verge, outward unit vector, forward,
## road height and the ground height under the barrier.
func _frame(world: WorldData, side: float, q: float) -> Dictionary:
	var pose := world.pose_at(clampf(q, 0.0, world.length))
	var p: Vector3 = pose["pos"]
	var fwd: Vector3 = pose["flat_forward"]
	var out := (fwd.cross(Vector3.UP) * side).normalized()
	var hw := float(pose["half_width"])
	var face := p + out * (hw + BARRIER_OFF)
	var g := world.height_at(face.x, face.z)
	return {"face": Vector3(face.x, 0.0, face.z), "out": out, "fwd": fwd, "road_y": p.y, "ground": g}
