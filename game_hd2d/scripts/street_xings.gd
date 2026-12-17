extends Node3D
## Pedestrian crossings and traffic signals in built-up areas (owner, 14 Nov 2026), placed at load
## time from a hash of the route (no world rebuild needed), with UK road markings:
##   zebra    black and white stripes parallel to the kerb (3 m wide), a broken give-way line 1.1 m
##            before them on both sides, zig-zags along both edges and the centre line on each
##            approach (8 marks of 2 m), a flashing Belisha beacon on each pavement.
##   pelican  signal-controlled: two rows of square studs marking the crossing, a solid stop line
##            1.7 m before it across each approach lane, zig-zags beyond the stop lines, a signal
##            at the stop line on the near side and another beyond the crossing on the far side for
##            each direction.
##   signals  crossroads in built-up areas (two road arms facing each other): stop lines across the
##            main road's approach lanes beyond the mouths and across each side road's inbound lane
##            (instead of the give-way markings), signals for every approach.
## Lights always turn green for the rider: red until the rider is arriving (a few seconds out),
## then (side roads to amber) red + amber, green; back to amber and red once the rider has gone.
## plan() is shared with road.gd (no centre or edge lines under the zig-zags, no give-way markings
## on signalled arms) and road_props.gd (bus stops and post boxes keep clear, no give-way signs).
## Models: traffic_light and belisha slots (models.gd); without them the markings still appear.
## Use via preload("res://scripts/street_xings.gd"); main builds it after road_props and calls
## update() every ride frame.

const PAINT_SHADER := preload("res://shaders/street_paint.gdshader")
const JB := preload("res://scripts/junction_box.gd")
const BELISHA_H := 3.0         # Belisha beacon height incl. its globe (m)
const SIGNAL_H := 3.3          # traffic signal pole height (m)
const BAND := 3.0              # crossing width along the road (m)
const ZEBRA_GW := 1.1          # zebra: give-way line this far before the stripes
const PELICAN_STOP := 1.7      # pelican: stop line this far before the studs
const ZIG_MARKS := 8           # zig-zag marks on each approach
const ZIG_LEN := 2.0           # length of one zig-zag mark (m)
const SIG_STOP_PAD := 2.5      # junction: stop line this far beyond the mouth's kerb fillet
const LIGHT_NEAR := 150.0      # m: detailed signal / beacon model within this, simplified beyond

var world: WorldData
var keep_left := true
var tarmac_mat: Material = null     # road.gd plain_mat: the road's own surface (passing places)
var groups: Array = []         # signal groups: {state, t, approaches: [{q, a}], main: [head], side: [head]}
var beacons: Array = []        # Belisha globes (MeshInstance3D), flashing
var counts := {}
var where: Array = []          # km of the crossings and signals, for testing
var _time := 0.0
var _mats := {}

# ------------------------------------------------------------------------- the plan
static func _h(a: float, b := 0.0) -> float:
	return fposmod(sin(a * 12.9898 + b * 78.233) * 43758.5453, 1.0)

## Where the crossings and signal junctions are (cached on the world):
## {crossings: [{s, kind: zebra|pelican, ctrl: [s0, s1]}], signals: [{s, arms: [index, index], d}],
##  signal_arms: {arm index: true}}. ctrl = the stretch with zig-zags instead of edge / centre lines;
## d = the junction's stop lines are this far before / after its centre.
static func plan(world: WorldData) -> Dictionary:
	if world.has_meta("xings"):
		return world.get_meta("xings")
	var out := {"crossings": [], "signals": [], "signal_arms": {}}
	var arms := world.junction_arms
	var real: bool = world.traffic_signals != null
	# Junction boxes with signals: every approach gets a stop line and a signal (_box_junction).
	for k in world.junction_boxes.size():
		var b: Dictionary = world.junction_boxes[k]
		if not bool(b.get("signals", false)):
			continue
		var arms_in: Array = []
		for r in b["roads"]:
			if int(r["arm"]) >= 0:
				arms_in.append(int(r["arm"]))
				out["signal_arms"][int(r["arm"])] = true
		var rr := float(b["r"]) + 0.5
		(out["signals"] as Array).append({"s": float(b["s"]), "arms": arms_in, "d": rr, "d0": rr, "d1": rr, "box": k})
	if real:
		_real_signals(world, out)
	for i in (0 if real else arms.size()):
		var a: Dictionary = arms[i]
		if str(a.get("kind", "road")) != "road" or (out["signal_arms"] as Dictionary).has(i):
			continue
		for j in range(i + 1, arms.size()):
			var b: Dictionary = arms[j]
			if str(b.get("kind", "road")) != "road" or (out["signal_arms"] as Dictionary).has(j):
				continue
			# Roads crossing: side roads facing each other, straight across or staggered (within 30 m).
			var ds := absf(float(a["s"]) - float(b["s"]))
			if float(a.get("side", 0.0)) * float(b.get("side", 0.0)) >= 0.0 or ds > 30.0:
				continue
			var sj := (float(a["s"]) + float(b["s"])) * 0.5
			if not _built_up_near(world, sj, 200.0):
				continue
			if world.in_turnaround(sj, 30.0) or world.on_bridge(sj):
				continue
			var d := ds * 0.5 + maxf(float(a["hw"]), float(b["hw"])) + 6.0 + SIG_STOP_PAD
			(out["signals"] as Array).append({"s": sj, "arms": [i, j], "d": d})
			out["signal_arms"][i] = true
			out["signal_arms"][j] = true
			break
	var L := world.length
	var s := 150.0 + 200.0 * _h(3.0, 1.0)
	var last := -1e9
	var k := 0
	while s < L - 60.0:
		if s - last > 350.0 and _crossing_ok(world, s, out["signals"]) and _clear_of_crossings(s, out["crossings"], 200.0):
			# With the map's signals the pelicans are the real ones (_real_signals): made-up ones are zebras.
			var kind := "zebra" if real or _h(float(k) * 7.31 + 2.0, 21.0) < 0.5 else "pelican"
			k += 1
			var reach := BAND * 0.5 + (ZEBRA_GW + 0.1 if kind == "zebra" else PELICAN_STOP + 0.3) + ZIG_MARKS * ZIG_LEN + 0.5
			(out["crossings"] as Array).append({"s": s, "kind": kind, "ctrl": [s - reach, s + reach]})
			last = s
			s += 450.0 + 650.0 * _h(s, 22.0)
		else:
			s += 15.0
	world.set_meta("xings", out)
	return out

## The map's traffic signals (world.traffic_signals, builder junctions.signal_sites; owner, 15 Nov
## 2026: "this is really a cross roads with lights"): a site with side roads within SIG_ARM_REACH m
## is a signal junction - whatever the arms' sides, so a crossroads where the route turns works too -
## with its stop lines just outside the junction on each approach (d0 before, d1 after its centre);
## a site with no side road is a pelican crossing where the road allows one.
const SIG_ARM_REACH := 35.0

static func _real_signals(world: WorldData, out: Dictionary) -> void:
	var arms := world.junction_arms
	for sig in world.traffic_signals:
		var ss := float(sig["s"])
		if world.in_turnaround(ss, 30.0) or world.on_bridge(ss):
			continue
		if JB.box_at_s(world, ss, 30.0) >= 0:
			continue      # a junction box takes these signals

		var near: Array = []
		var smin := ss
		var smax := ss
		var ahw := 0.0
		for i in arms.size():
			var a: Dictionary = arms[i]
			if str(a.get("kind", "road")) != "road" or (out["signal_arms"] as Dictionary).has(i):
				continue
			if absf(float(a["s"]) - ss) < SIG_ARM_REACH:
				near.append(i)
				smin = minf(smin, float(a["s"]))
				smax = maxf(smax, float(a["s"]))
				ahw = maxf(ahw, float(a["hw"]))
		if near.is_empty():
			if _crossing_ok(world, ss, out["signals"]) and _clear_of_crossings(ss, out["crossings"], 60.0):
				var reach := BAND * 0.5 + PELICAN_STOP + 0.3 + ZIG_MARKS * ZIG_LEN + 0.5
				(out["crossings"] as Array).append({"s": ss, "kind": "pelican", "ctrl": [ss - reach, ss + reach]})
			continue
		var sj := (smin + smax) * 0.5
		var d0 := sj - smin + ahw + 6.0 + SIG_STOP_PAD
		var d1 := smax - sj + ahw + 6.0 + SIG_STOP_PAD
		(out["signals"] as Array).append({"s": sj, "arms": near, "d": maxf(d0, d1), "d0": d0, "d1": d1})
		for i in near:
			out["signal_arms"][i] = true

static func _clear_of_crossings(s: float, crossings: Array, gap: float) -> bool:
	for c in crossings:
		if absf(float(c["s"]) - s) < gap:
			return false
	return true

## A crossing needs: a two-way road with a centre line, pavements on both sides all the way through,
## straight road, no side road or track within 45 m, no signals within 90 m, no bridge, no turning
## loop, and not across a loop's lap line.
static func _crossing_ok(world: WorldData, s: float, signals: Array) -> bool:
	if world.road_class_at(s) < WorldData.ROAD_LOCAL:
		return false
	if world.closed and (s < 40.0 or s > world.length - 40.0):
		return false
	if JB.box_at_s(world, s, 40.0) >= 0:
		return false
	var po := world.pose_at(s)
	if float(po["half_width"]) < 2.7:
		return false
	var q := s - 25.0
	while q <= s + 25.0:
		if not (world.pavement_at(q, -1.0) and world.pavement_at(q, 1.0)) or world.on_bridge(q):
			return false
		q += 5.0
	if not world.arms_between(s - 45.0, s + 45.0).is_empty() or world.in_turnaround(s, 40.0):
		return false
	for g in signals:
		if absf(float(g["s"]) - s) < 90.0:
			return false
	var fa: Vector3 = world.pose_at(s - 25.0)["flat_forward"]
	var fb: Vector3 = world.pose_at(s + 25.0)["flat_forward"]
	return fa.angle_to(fb) < deg_to_rad(7.0)

## Built-up road (a TOWN zone on either side) within `reach` m of s.
static func _built_up_near(world: WorldData, s: float, reach: float) -> bool:
	var q := s - reach
	while q <= s + reach:
		var qq := fposmod(q, world.length) if world.closed else clampf(q, 0.0, world.length)
		if world.zone_at(qq, -1.0) == WorldData.ZONE_TOWN or world.zone_at(qq, 1.0) == WorldData.ZONE_TOWN:
			return true
		q += 20.0
	return false

## Is route distance s clear of every crossing's controlled area and every signal junction (by pad m)?
static func clear_of(world: WorldData, s: float, pad: float) -> bool:
	var p := plan(world)
	for c in p["crossings"]:
		var r: Array = c["ctrl"]
		if s > float(r[0]) - pad and s < float(r[1]) + pad:
			return false
	for g in p["signals"]:
		if absf(s - float(g["s"])) < float(g["d"]) + pad:
			return false
	return true

# ------------------------------------------------------------------------- building
func build(w: WorldData, models: CustomModels, kl: bool) -> void:
	for c in get_children():
		c.queue_free()
	groups.clear()
	beacons.clear()
	counts.clear()
	where.clear()
	world = w
	keep_left = kl
	if world == null:
		return
	var p := plan(world)
	_mats = {"white": _paint(Color(0.86, 0.86, 0.82), 0.6), "black": _paint(Color(0.03, 0.03, 0.035), 0.8)}
	var tl: Dictionary = models.variants["traffic_light"][0] if models.has("traffic_light") else {}
	var bl: Dictionary = models.variants["belisha"][0] if models.has("belisha") else {}
	var lamps := _lamp_spots(tl["near"]) if not tl.is_empty() else {}
	var globe := _globe(bl["near"]) if not bl.is_empty() else {}
	# (a journey section builds only what lies on its own stretch of the route: the next / previous section
	# builds the rest, so nothing is there twice where the two overlap)
	for c in p["crossings"]:
		if not world.owns_s(float(c["s"])):
			continue
		if str(c["kind"]) == "zebra":
			_zebra(c, bl, globe)
		else:
			_pelican(c, tl, lamps)
		where.append("%s %.2f" % [c["kind"], float(c["s"]) / 1000.0])
	for g in p["signals"]:
		if g.has("box") or not world.owns_s(float(g["s"])):
			continue
		_signal_junction(g, tl, lamps)
		where.append("signals %.2f" % (float(g["s"]) / 1000.0))
	_bus_bays()
	_gateways(p)
	_passing_places(p)
	for k in world.junction_boxes.size():
		var b: Dictionary = world.junction_boxes[k]
		if not world.owns_s(float(b.get("s", 0.0))):
			continue
		_box_junction(b, tl, lamps)
		where.append("%s box %.2f" % ["signal" if bool(b.get("signals", false)) else "give-way", float(b["s"]) / 1000.0])
	for g in groups:
		_show(g)
	print("Street crossings: ", counts, " at (km): ", where, "  signal lamps: ", "found in the model" if lamps.get("found", false) else "default spots")

static func _paint(c: Color, rough: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = PAINT_SHADER
	m.set_shader_parameter("color", c)
	m.set_shader_parameter("roughness", rough)
	return m

func _count(k: String) -> void:
	counts[k] = int(counts.get(k, 0)) + 1

func _wrap(s: float) -> float:
	return fposmod(s, world.length) if world.closed else clampf(s, 0.0, world.length)

## The road at s: centre point, flat forward, right, half width.
func _frame(s: float) -> Dictionary:
	var po := world.pose_at(_wrap(s))
	var f: Vector3 = po["flat_forward"]
	return {"pos": po["pos"], "f": f, "r": f.cross(Vector3.UP).normalized(), "hw": float(po["half_width"])}

## The road surface at distance s and lateral offset u (+ = right), lifted onto the crowned ribbon.
func _P(s: float, u: float) -> Vector3:
	var fr := _frame(s)
	return (fr["pos"] as Vector3) + (fr["r"] as Vector3) * u + Vector3(0, _lift(u, fr["hw"]), 0)

## road.gd's ribbon is 5 cm higher in the middle than at the edges; paint sits a hair above it.
static func _lift(u: float, hw: float) -> float:
	return 0.05 * (1.0 - clampf(absf(u) / maxf(hw, 0.5), 0.0, 1.0)) + 0.014

## A painted patch from s0 to s1 along the road and u0 to u1 across it.
func _patch(st: SurfaceTool, s0: float, s1: float, u0: float, u1: float) -> void:
	MeshLib._quad(st, _P(s0, u0), _P(s1, u0), _P(s1, u1), _P(s0, u1), Vector3.UP)

## A painted line w wide from (sa, ua) to (sb, ub).
func _seg(st: SurfaceTool, sa: float, ua: float, sb: float, ub: float, w: float) -> void:
	var a := _P(sa, ua)
	var b := _P(sb, ub)
	var d := b - a
	d.y = 0.0
	var ext := d.normalized() * (w * 0.5)
	var n := d.normalized().cross(Vector3.UP) * (w * 0.5)
	a -= ext
	b += ext
	MeshLib._quad(st, a - n, b - n, b + n, a + n, Vector3.UP)

## Zig-zag line: ZIG_MARKS marks from s_from going `dir` along the road, swinging about u_base.
func _zig(st: SurfaceTool, s_from: float, dir: float, u_base: float) -> void:
	var ps := s_from
	var pu := u_base + 0.13
	for k in range(1, ZIG_MARKS + 1):
		var sk := s_from + dir * ZIG_LEN * k
		var uk := u_base + (0.13 if k % 2 == 0 else -0.13)
		_seg(st, ps, pu, sk, uk, 0.1)
		ps = sk
		pu = uk

## Zig-zags run along both edges, and along the centre line on a two-way road.
func _zig_bases(hw: float) -> Array:
	return [-(hw - 0.45), 0.0, hw - 0.45] if hw > 2.7 else [-(hw - 0.45), hw - 0.45]

## The approach lane of traffic going +s (dir 1) or -s (dir -1): [u0, u1].
func _lane(dir: float, hw: float) -> Array:
	var left := (dir > 0.0) == keep_left
	return [-hw + 0.12, -0.08] if left else [0.08, hw - 0.12]

func _commit(st: SurfaceTool, mat: Material) -> void:
	var mesh := st.commit()
	if mesh == null or mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

static func _st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

## Basis whose +Z points along d (flat), +Y up, scaled uniformly.
static func _facing(d: Vector3, sc: float) -> Basis:
	var z := Vector3(d.x, 0, d.z).normalized()
	var x := Vector3.UP.cross(z).normalized()
	return Basis(x * sc, Vector3.UP * sc, z * sc)

## A drop-in model at xf: the detailed mesh close up, the simplified one beyond.
func _model(m: Dictionary, xf: Transform3D) -> void:
	for lod in ["near", "far"]:
		var mi := MeshInstance3D.new()
		mi.mesh = m[lod]
		mi.transform = xf
		if lod == "near":
			mi.visibility_range_end = LIGHT_NEAR
			mi.visibility_range_end_margin = 5.0
		else:
			mi.visibility_range_begin = LIGHT_NEAR
			mi.visibility_range_end = 700.0
			mi.visibility_range_end_margin = 30.0
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(mi)

## A lamp that lights up: an emissive sphere (squashed by the basis for a signal lens), hidden when off.
func _lamp(xf: Transform3D, r: float, col: Color, energy: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = 2.0 * r
	sm.radial_segments = 16
	sm.rings = 8
	mi.mesh = sm
	var mat := _paint(col, 0.3)
	mat.set_shader_parameter("emission_color", col)
	mat.set_shader_parameter("emission_energy", energy)
	mi.material_override = mat
	mi.transform = xf
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 900.0
	mi.visible = false
	add_child(mi)
	return mi

# ------------------------------------------------------------------------- zebra
func _zebra(c: Dictionary, bl: Dictionary, globe: Dictionary) -> void:
	var s: float = c["s"]
	var hw: float = _frame(s)["hw"]
	var stw := _st()
	var stb := _st()
	var s0 := s - BAND * 0.5
	var s1 := s + BAND * 0.5
	# Stripes parallel to the kerb, alternately white and black, 0.5-0.7 m wide, kerb to kerb.
	var n := maxi(3, int(round(2.0 * hw / 0.6)))
	var w := 2.0 * hw / n
	for k in n:
		var u0 := -hw + k * w + (0.05 if k == 0 else 0.0)
		var u1 := -hw + (k + 1) * w - (0.05 if k == n - 1 else 0.0)
		_patch(stw if k % 2 == 0 else stb, s0, s1, u0, u1)
	# Give-way lines (600 mm marks, 300 mm gaps, 200 mm wide) across the road on both sides.
	for sg: float in [s0 - ZEBRA_GW, s1 + ZEBRA_GW]:
		var u := -hw + 0.15
		while u + 0.6 <= hw - 0.1:
			_patch(stw, sg - 0.1, sg + 0.1, u, u + 0.6)
			u += 0.9
	for ub in _zig_bases(hw):
		_zig(stw, s0 - ZEBRA_GW - 0.1, -1.0, ub)
		_zig(stw, s1 + ZEBRA_GW + 0.1, 1.0, ub)
	_commit(stw, _mats["white"])
	_commit(stb, _mats["black"])
	# A Belisha beacon at the kerb on each pavement, its globe flashing amber.
	if not bl.is_empty():
		var fr := _frame(s)
		for side: float in [-1.0, 1.0]:
			var p: Vector3 = (fr["pos"] as Vector3) + (fr["r"] as Vector3) * side * (hw + 0.45)
			p.y = (fr["pos"] as Vector3).y + WorldData.KERB_H
			var xf := Transform3D(_facing(-(fr["r"] as Vector3) * side, BELISHA_H), p)
			_model(bl, xf)
			if not globe.is_empty():
				beacons.append(_lamp(Transform3D(Basis(), xf * (globe["c"] as Vector3)), float(globe["r"]) * BELISHA_H * 1.06,
					Color(1.0, 0.55, 0.08), 3.0))
	_count("zebra")

# ------------------------------------------------------------------------- pelican
func _pelican(c: Dictionary, tl: Dictionary, lamps: Dictionary) -> void:
	var s: float = c["s"]
	var fr := _frame(s)
	var hw: float = fr["hw"]
	var stw := _st()
	var s0 := s - BAND * 0.5
	var s1 := s + BAND * 0.5
	# Two rows of square studs marking the crossing.
	var u := -hw + 0.15
	while u + 0.15 <= hw - 0.1:
		_patch(stw, s0 - 0.15, s0, u, u + 0.15)
		_patch(stw, s1, s1 + 0.15, u, u + 0.15)
		u += 0.35
	# Stop lines across each approach lane, zig-zags beyond them.
	var sa := s0 - PELICAN_STOP          # traffic going +s stops before this
	var sb := s1 + PELICAN_STOP          # traffic going -s stops before this
	var la := _lane(1.0, hw)
	var lb := _lane(-1.0, hw)
	_patch(stw, sa - 0.3, sa, la[0], la[1])
	_patch(stw, sb, sb + 0.3, lb[0], lb[1])
	for ub in _zig_bases(hw):
		_zig(stw, sa - 0.3, -1.0, ub)
		_zig(stw, sb + 0.3, 1.0, ub)
	_commit(stw, _mats["white"])
	if not tl.is_empty():
		var near_side := -1.0 if keep_left else 1.0      # the kerb traffic going +s keeps to
		var f: Vector3 = fr["f"]
		var g := {"state": "red", "t": 0.0, "approaches": [], "main": [], "side": [], "what": "pelican %.2f km" % (s / 1000.0)}
		# Each direction: a signal at its stop line on the near side and one beyond the crossing on
		# the far side (two heads back to back on each pole).
		for spot in [[sa - 0.4, near_side], [sb + 0.4, -near_side]]:
			(g["main"] as Array).append(_signal_at(tl, lamps, spot[0], spot[1], -f))
			(g["main"] as Array).append(_signal_at(tl, lamps, spot[0], spot[1], f))
		g["approaches"] = [{"q": _P(sa, near_side * hw * 0.5), "a": f}, {"q": _P(sb, -near_side * hw * 0.5), "a": -f}]
		groups.append(g)
	_count("pelican")

# ------------------------------------------------------------------------- bus stop bays
## Bus stop markings (owner, 15 Nov 2026: "add bus stop markings to road"; then "doesnt look like UK
## bus stop markings"), the UK bus stop bay (TSRGD diagram 1025.1) beside every town shelter
## road_props.gd placed: a bold (200 mm) broken yellow line BUS_BAY_W out from the kerb (kept clear of
## the centre line), splayed in to the kerb at about 45 degrees at both ends, and BUS STOP in big
## yellow block letters along the bay, readable from the footway - painted geometry like the other
## road markings. The bay runs from BUS_BAY_BEFORE m before the shelter (the way traffic on that side
## comes) to BUS_BAY_AFTER m past it.
const BUS_BAY_W := 2.6
const BUS_BAY_BEFORE := 22.0
const BUS_BAY_AFTER := 9.0
const BUS_LINE_W := 0.2
const BUS_LETTER_H := 1.5      # m across the bay
const YELLOW := Color(0.92, 0.72, 0.08)
var _bay_labels: Array = []    # (none now: the lettering is paint)

## Block letters on a 4 x 6 grid: [x0, y0, x1, y1] strokes, y up from the baseline.
const GLYPHS := {
	"B": [[0, 0, 1, 6], [0, 5, 3, 6], [0, 2.5, 3, 3.5], [0, 0, 3, 1], [3, 3.4, 4, 5.1], [3, 0.9, 4, 2.6]],
	"U": [[0, 0, 1, 6], [3, 0, 4, 6], [0, 0, 4, 1]],
	"S": [[0, 5, 4, 6], [0, 2.5, 4, 3.5], [0, 0, 4, 1], [0, 3.5, 1, 5], [3, 1, 4, 2.5]],
	"T": [[0, 5, 4, 6], [1.5, 0, 2.5, 5]],
	"O": [[0, 0, 1, 6], [3, 0, 4, 6], [0, 5, 4, 6], [0, 0, 4, 1]],
	"P": [[0, 0, 1, 6], [0, 5, 4, 6], [0, 2.5, 4, 3.5], [3, 3.5, 4, 5]],
	"L": [[0, 0, 1, 6], [0, 0, 4, 1]],
	"W": [[0, 0, 1, 6], [3, 0, 4, 6], [0, 0, 4, 1], [1.5, 0, 2.5, 3.5]],
}

func _bus_bays() -> void:
	_bay_labels.clear()
	var bays: Array = world.get_meta("bus_stops", [])
	if bays.is_empty():
		return
	if not _mats.has("yellow"):
		_mats["yellow"] = _paint(YELLOW, 0.6)
	var sty := _st()
	for b in bays:
		var s: float = b["s"]
		if world.road_class_at(s) < WorldData.ROAD_LOCAL or not world.owns_s(s):
			continue
		var side: float = b["side"]
		# Traffic beside this kerb travels +s on the near side (-1 when keeping left), -s on the other.
		var dir := 1.0 if (side < 0.0) == keep_left else -1.0
		var sa := s - dir * BUS_BAY_BEFORE
		var sb := s + dir * BUS_BAY_AFTER
		var s0 := minf(sa, sb)
		var s1 := maxf(sa, sb)
		if world.closed and (s0 < 0.0 or s1 > world.length):
			continue
		var hw0: float = _frame(s)["hw"]
		var kerb_d := 0.15                                   # from the carriageway edge
		var width := minf(BUS_BAY_W, hw0 - 0.4 - kerb_d)      # never onto the centre line
		var kerb := side * (hw0 - kerb_d)
		var inner := side * (hw0 - kerb_d - width)
		var taper := 0.0                                     # square ends (no splays)
		# the long broken line (1 m marks, 0.6 m gaps)
		var q := s0 + taper
		while q < s1 - taper - 0.2:
			_seg(sty, q, inner, minf(q + 1.0, s1 - taper), inner, BUS_LINE_W)
			q += 1.6
		# square ends: a solid bar straight out from the kerb to the long line
		for e in [s0 + taper, s1 - taper]:
			_seg(sty, e, kerb, e, inner, BUS_LINE_W)
		# BUS / STOP on two lines across the lane, read by traffic arriving (letters stretched along
		# the road), STOP the nearer, centred in the bay's first half.
		var ux := minf(0.13, (width - 0.35) / 19.0)        # across the lane per grid unit
		var uy := ux * 2.6                                  # along the road per grid unit (stretched)
		var u_mid := (kerb + inner) * 0.5
		# centred in the box along the road (owner: "move the bus stop text into the middle of the
		# rectangle"): the two lines and the gap between them take 14.5 grid units
		var s_text := (s0 + s1) * 0.5 - dir * 14.5 * uy * 0.5
		var lines := [["STOP", 0.0], ["BUS", 6.0 + 2.5]]
		for ln in lines:
			var word: String = ln[0]
			var w_units := float(word.length()) * 5.0 - 1.0
			var x := -w_units * 0.5
			for ch in word:
				for r in GLYPHS[ch]:
					var g0 := Vector2(x + float(r[0]), float(r[1]) + float(ln[1]))
					var g1 := Vector2(x + float(r[2]), float(r[3]) + float(ln[1]))
					var ua := u_mid + dir * g0.x * ux
					var ub := u_mid + dir * g1.x * ux
					var sa2 := s_text + dir * g0.y * uy
					var sb2 := s_text + dir * g1.y * uy
					MeshLib._quad(sty, _P(sa2, ua), _P(sb2, ua), _P(sb2, ub), _P(sa2, ub), Vector3.UP)
				x += 5.0
		_count("bus stop bays")
	_commit(sty, _mats["yellow"])

# ------------------------------------------------------------------------- village gateways, SLOW
## Painted British road furniture (owner, 20 Nov 2026: "little ways to improve immersiveness, very
## symbolic to britains roads"):
##  - village gateways: where the road enters a built-up area (both ways), the inbound lane gets
##    GATE_LEN m of red surfacing, white "dragon's teeth" along both edges at its start and SLOW;
##  - SLOW in the approach lane BEND_AHEAD m before a sharp bend on country roads (radius under
##    BEND_R), at least BEND_GAP m apart.
## Nothing within CLEAR m of a crossing, junction box, roundabout, turning loop or bridge.
const GATE_LEN := 26.0
const BEND_R := 70.0
const BEND_AHEAD := 45.0
const BEND_GAP := 350.0
const CLEAR := 40.0
const RED_SURFACE := Color(0.46, 0.13, 0.09)

func _gateways(p: Dictionary) -> void:
	if not _mats.has("red"):
		_mats["red"] = _paint(RED_SURFACE, 0.9)
	var red := _st()
	var white := _st()
	var avoid: Array = []
	for c in p["crossings"]:
		avoid.append(float(c["s"]))
	for g in p["signals"]:
		avoid.append(float(g["s"]))
	for b in world.junction_boxes:
		avoid.append(float(b["s"]))
	var bays: Array = []
	for bs in world.get_meta("bus_stops", []):            # their bays carry BUS STOP lettering
		bays.append(float(bs["s"]))
	var L := world.length
	var step := 10.0
	var town := func(q: float) -> bool:
		var qq := _wrap(q)
		return world.zone_at(qq, -1.0) == WorldData.ZONE_TOWN or world.zone_at(qq, 1.0) == WorldData.ZONE_TOWN
	var clear := func(q: float) -> bool:
		var qq := _wrap(q)
		if world.on_bridge(qq) or world.in_turnaround(qq, CLEAR) or world.in_roundabout_stretch(qq, CLEAR) or world.in_flare(qq):
			return false
		for a in avoid:
			var d := absf(qq - float(a))
			if world.closed:
				d = minf(d, L - d)
			if d < CLEAR:
				return false
		for bq in bays:                                     # a bay runs 22 m before to 9 m past its stop
			if absf(qq - float(bq)) < 30.0:
				return false
		return true
	var n_gate := 0
	var q := step
	var prev: bool = town.call(0.0)
	while q < L - step:
		var now: bool = town.call(q)
		if now != prev:
			# entering (+s traffic) where it becomes built-up, leaving (-s traffic arriving) where it stops
			var into: bool = now
			var ok: bool = true
			for k in 6:                       # the built-up side must last 60 m, the open side 60 m
				# entering: built-up at q, q+10 ... and open at q-10, q-20 ...; leaving: open at q, q+10 ...
				var built_q := q + k * 10.0 if into else q - 10.0 - k * 10.0
				var open_q := q - 10.0 - k * 10.0 if into else q + k * 10.0
				if town.call(built_q) != true or town.call(open_q) != false:
					ok = false
					break
			if ok:
				var dir := 1.0 if into else -1.0
				var s_start := q - dir * GATE_LEN      # the red begins before the first houses
				if clear.call(s_start) and clear.call(q) and world.owns_s(_wrap(s_start)):
					_gateway(red, white, s_start, dir)
					n_gate += 1
					where.append("gateway %.2f %s" % [_wrap(s_start) / 1000.0, "in" if into else "out"])
					avoid.append(_wrap(s_start))       # no SLOW for a bend right on top of a gateway
					avoid.append(_wrap(q))
		prev = now
		q += step
	# SLOW before sharp bends out in the country
	var n_slow := 0
	var last := -1e9
	q = BEND_AHEAD + 20.0
	while q < L - 30.0:
		var kmax := 0.0
		for k in 4:
			kmax = maxf(kmax, absf(world.curvature_at(_wrap(q + k * 8.0))))
		if kmax > 1.0 / BEND_R and q - last > BEND_GAP:
			var sw := q - BEND_AHEAD
			if not town.call(sw) and clear.call(sw) and clear.call(q):
				var hw: float = _frame(sw)["hw"]
				if hw > 2.2 and world.owns_s(_wrap(sw)):
					var ln := _lane(1.0, hw)
					_word(white, "SLOW", sw, (float(ln[0]) + float(ln[1])) * 0.5, 1.0, minf(0.13, (absf(float(ln[1]) - float(ln[0])) - 0.4) / 19.0))
					n_slow += 1
					last = q
					where.append("SLOW %.2f" % (_wrap(sw) / 1000.0))
		q += 10.0
	_commit(red, _mats["red"])
	_commit(white, _mats["white"])
	counts["village gateways"] = n_gate
	counts["SLOW before bends"] = n_slow

func _gateway(red: SurfaceTool, white: SurfaceTool, s0: float, dir: float) -> void:
	var hw: float = _frame(s0)["hw"]
	var ln := _lane(dir, hw)
	var u0: float = ln[0]
	var u1: float = ln[1]
	var s1 := s0 + dir * GATE_LEN
	# red surfacing over the inbound lane, a little under the white paint
	var k := 0
	var n := int(GATE_LEN / 2.0)
	while k < n:
		var a := s0 + dir * GATE_LEN * float(k) / n
		var b := s0 + dir * GATE_LEN * float(k + 1) / n
		var pa := [_P(a, u0), _P(b, u0), _P(b, u1), _P(a, u1)]
		for i in 4:
			pa[i].y -= 0.004
		MeshLib._quad(red, pa[0], pa[1], pa[2], pa[3], Vector3.UP)
		k += 1
	# dragon's teeth: white triangles along both edges of the lane, pointing the way traffic goes
	for e in [u0, u1]:
		var inward := 1.0 if e == u0 else -1.0
		for t in 4:
			var sa := s0 + dir * (1.0 + t * 1.6)
			var sb := sa + dir * 1.2
			var base0 := _P(sa, e)
			var base1 := _P(sa, e + inward * 0.55)
			var tip := _P(sb, e + inward * 0.12)
			MeshLib._tri(white, base0, tip, base1, Vector3.UP, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1))
			MeshLib._tri(white, base0, base1, tip, Vector3.UP, Vector2(0, 0), Vector2(1, 1), Vector2(1, 0))
	# SLOW on the red, read by arriving traffic
	_word(white, "SLOW", s0 + dir * GATE_LEN * 0.42, (u0 + u1) * 0.5, dir, minf(0.13, (absf(u1 - u0) - 0.4) / 19.0))

# ------------------------------------------------------------------------- passing places
## Single-track roads (half width under NARROW_HW, at least NARROW_MIN m of it out in the country) get
## a passing place every PASS_GAP m, sides alternating: a tarmac bay BAY_LEN m long and BAY_DEPTH m
## deep beyond the edge with tapered ends, and a white diamond sign on a post at its far end facing the
## traffic on that side (the Highland style). The bays go into world.bays, so no grass grows on them.
const NARROW_HW := 2.3
const NARROW_MIN := 150.0
const PASS_GAP := Vector2(170.0, 300.0)
const BAY_LEN := 16.0
const BAY_TAPER := 6.0
const BAY_DEPTH := 2.4
const BAY_COL := Color(0.25, 0.25, 0.25)      # sRGB: a weathered tarmac grey like the lane

func _passing_places(p: Dictionary) -> void:
	world.bays = []
	var L := world.length
	var avoid: Array = []
	for c in p["crossings"]:
		avoid.append(float(c["s"]))
	for g in p["signals"]:
		avoid.append(float(g["s"]))
	for b in world.junction_boxes:
		avoid.append(float(b["s"]))
	var ok_at := func(q: float) -> bool:
		var qq := _wrap(q)
		if _frame(qq)["hw"] >= NARROW_HW or world.surface_at(qq) != 0:
			return false                  # (tarmac lanes only: a gravel track has no made-up bays)
		if world.zone_at(qq, -1.0) == WorldData.ZONE_TOWN or world.zone_at(qq, 1.0) == WorldData.ZONE_TOWN:
			return false
		if world.on_bridge(qq) or world.in_turnaround(qq, 30.0) or world.in_roundabout_stretch(qq, 30.0) or world.in_flare(qq):
			return false
		for a in avoid:
			var d := absf(qq - float(a))
			if world.closed:
				d = minf(d, L - d)
			if d < 40.0:
				return false
		return true
	var tar := _st()
	var sign_st := _st()
	var post_st := _st()
	var n := 0
	var side := -1.0 if keep_left else 1.0
	var run := 0.0
	var next_at := -1.0
	var q := 0.0
	var span := BAY_LEN + 2.0 * BAY_TAPER
	var rng := RandomNumberGenerator.new()
	rng.seed = int(L)
	while q < L - span:
		if not ok_at.call(q):
			run = 0.0
			q += 10.0
			continue
		run += 10.0
		if run >= NARROW_MIN and (next_at < 0.0 or q >= next_at):
			var good := true
			for k in int(span / 4.0) + 1:
				if not ok_at.call(q + k * 4.0):
					good = false
					break
			if good and world.arms_between(_wrap(q - 10.0), _wrap(q + span + 10.0)).is_empty():
				if world.owns_s(_wrap(q)):
					_bay(tar, sign_st, post_st, q, side)
				else:      # a journey section: the next / previous section draws it (its outline still keeps grass off)
					_bay(_st(), _st(), _st(), q, side)
				n += 1
				where.append("passing place %.2f %s" % [_wrap(q) / 1000.0, "L" if side < 0.0 else "R"])
				side = -side
				next_at = q + span + rng.randf_range(PASS_GAP.x, PASS_GAP.y)
		q += 10.0
	if n > 0:
		_commit(tar, tarmac_mat if tarmac_mat != null else _paint(BAY_COL, 0.92))
		_commit(sign_st, _mats["white"])
		_commit(post_st, _paint(Color(0.35, 0.35, 0.36), 0.6))
	counts["passing places"] = n

func _bay(tar: SurfaceTool, sign_st: SurfaceTool, post_st: SurfaceTool, s0: float, side: float) -> void:
	var span := BAY_LEN + 2.0 * BAY_TAPER
	var steps := int(span / 2.0)
	var outline := PackedVector2Array()
	var inner: Array = []
	var outer: Array = []
	for k in steps + 1:
		var t := span * float(k) / steps
		var depth := BAY_DEPTH * smoothstep(0.0, BAY_TAPER, t) * smoothstep(0.0, BAY_TAPER, span - t)
		var hw: float = _frame(s0 + t)["hw"]
		var a := _P(s0 + t, side * (hw - 0.05))
		var b := _P(s0 + t, side * (hw + depth))
		b.y = a.y - 0.01
		inner.append(a)
		outer.append(b)
	for k in steps:
		if side > 0.0:
			MeshLib._quad(tar, inner[k], inner[k + 1], outer[k + 1], outer[k], Vector3.UP)
		else:
			MeshLib._quad(tar, inner[k], outer[k], outer[k + 1], inner[k + 1], Vector3.UP)
	for v in inner:
		outline.append(Vector2(v.x, v.z))
	for k in range(outer.size() - 1, -1, -1):
		var v: Vector3 = outer[k]
		var fr := _frame(s0 + span * float(k) / steps)
		var w: Vector3 = v + (fr["r"] as Vector3) * side * 0.4      # grass kept a little further back
		outline.append(Vector2(w.x, w.z))
	var rect := Rect2(outline[0], Vector2.ZERO)
	for v in outline:
		rect = rect.expand(v)
	world.bays.append({"rect": rect, "poly": outline})
	# the sign: at the far end of the bay (for traffic using it), facing that traffic
	var dir := 1.0 if (side < 0.0) == keep_left else -1.0
	var s_sign := s0 + (span - BAY_TAPER * 0.5 if dir > 0.0 else BAY_TAPER * 0.5)
	var fr2 := _frame(s_sign)
	var base: Vector3 = _P(s_sign, side * (float(fr2["hw"]) + BAY_DEPTH * 0.5 + 0.3))   # in the taper: clear of a hedge
	var f: Vector3 = fr2["f"]
	var r: Vector3 = fr2["r"]
	MeshLib._box(post_st, base + Vector3(-0.04, -0.3, -0.04), base + Vector3(0.04, 2.0, 0.04))
	var c := base + Vector3(0, 1.75, 0) - f * dir * 0.05
	var e := 0.33
	var up := Vector3.UP * e
	var across := r * e
	# both faces (the back plain white too)
	MeshLib._quad(sign_st, c - up, c - across, c + up, c + across, -f * dir)
	MeshLib._quad(sign_st, c - up, c + across, c + up, c - across, f * dir)

## A painted word in block letters (GLYPHS) across a lane, read by traffic going `dir`, centred on
## (s_c, u_mid); ux = metres across the lane per grid unit (letters are stretched 2.6x along the road).
func _word(st: SurfaceTool, word: String, s_c: float, u_mid: float, dir: float, ux: float) -> void:
	var uy := ux * 2.6
	var w_units := float(word.length()) * 5.0 - 1.0
	var x := -w_units * 0.5
	var s_text := s_c - dir * 3.0 * uy
	for ch in word:
		for r in GLYPHS[ch]:
			var ua := u_mid + dir * float(r[0] + x) * ux
			var ub := u_mid + dir * float(r[2] + x) * ux
			var sa2 := s_text + dir * float(r[1]) * uy
			var sb2 := s_text + dir * float(r[3]) * uy
			MeshLib._quad(st, _P(sa2, ua), _P(sb2, ua), _P(sb2, ub), _P(sa2, ub), Vector3.UP)
		x += 5.0

# ------------------------------------------------------------------------- junction boxes
## A square junction (junction_box.gd; the owner's crossroads diagram). On every road into it, just
## where its kerbs are straight again: with signals, a 0.3 m stop line across the inbound lane, a
## solid centre line leading up to it and a signal on the near-side kerb facing the traffic; without,
## a double broken give-way line on the minor roads. No lines inside the box.
func _box_junction(b: Dictionary, tl: Dictionary, lamps: Dictionary) -> void:
	var C: Vector2 = JB.centre(b)
	var R := float(b["r"])
	var lay: Dictionary = JB.layout(world, b)
	var rd: Array = lay["roads"]     # without doubles; `t` = where each road's kerbs are straight; `o` its offset
	var sig := bool(b.get("signals", false)) and not tl.is_empty()
	var maj: Array = JB.major_pair(rd)
	var top_rank := 0.0
	for r in rd:
		top_rank = maxf(top_rank, float(r["rank"]))
	var stw := _st()
	var g := {"state": "red", "t": 0.0, "approaches": [], "main": [], "side": [], "what": "junction %.2f km" % (float(b["s"]) / 1000.0)}
	var at := func(p: Vector2, lift: float) -> Vector3:
		return Vector3(p.x, JB.height(world, b, p) + 0.012 + lift, p.y)
	# A main road that is not the route's way through: its own smooth line, give-way lines along its edge (9 Dec 2026)
	var band: Dictionary = {} if bool(b.get("signals", false)) else JB.main_band(world, b)
	if not band.is_empty():
		_box_main_road(stw, b, lay, band, at)
	# Unsignalled priority junction with a straight-through main road: carry the main road's
	# hazard centreline and edge/mouth lines straight across the junction box so turning onto
	# a side road reads clearly as leaving the main road.
	if band.is_empty() and not bool(b.get("signals", false)) and maj.size() == 2:
		var ra: Dictionary = rd[int(maj[0])]
		var rb: Dictionary = rd[int(maj[1])]
		var ua: Vector2 = ra["u"]
		var ub: Vector2 = rb["u"]
		var axis := (ub - ua).normalized()
		var perp := Vector2(-axis.y, axis.x)
		var hw_m := minf(float(ra["hw"]), float(rb["hw"]))
		var base := C + ((ra.get("o", Vector2.ZERO) as Vector2) + (rb.get("o", Vector2.ZERO) as Vector2)) * 0.5
		# merged layout (junction_box.gd): when the main road is the route itself the lines follow the
		# route's own centre line across the box (it may bend or pass off the centre), else a straight line
		# between the two roads' real centre lines
		var follow := lay.has("merged") and int(ra["route"]) != 0 and int(rb["route"]) != 0 and lay.has("s_in") and lay.has("s_out")
		var s_mid := (float(lay.get("s_in", 0.0)) + float(lay.get("s_out", 0.0))) * 0.5
		var a_flip := 1.0
		if follow:
			var pm0: Dictionary = world.pose_at(s_mid)
			var ff0: Vector3 = pm0["flat_forward"]
			if Vector2(ff0.x, ff0.z).dot(axis) < 0.0:
				a_flip = -1.0
		var PM := func(along: float, lat: float) -> Vector3:
			if follow:
				var pm: Dictionary = world.pose_at(clampf(s_mid + along * a_flip, float(lay["s_in"]), float(lay["s_out"])))
				var pp: Vector3 = pm["pos"]
				var ff: Vector3 = pm["flat_forward"]
				var f2 := Vector2(ff.x, ff.z).normalized() * a_flip
				return at.call(Vector2(pp.x, pp.z) + Vector2(-f2.y, f2.x) * lat, 0.006)
			return at.call(base + axis * along + perp * lat, 0.006)
		# 1) Hazard-warning dashed centreline straight across the box (4.0 m dash / 2.0 m gap)
		if hw_m > 2.7:
			var sc := -R + 0.3
			while sc < R - 0.5:
				var s2 := minf(sc + 3.8, R - 0.25)
				if s2 > sc + 0.4:
					MeshLib._quad(stw, PM.call(sc, -0.06), PM.call(s2, -0.06), PM.call(s2, 0.06), PM.call(sc, 0.06), Vector3.UP)
				sc += 5.8
		# 2) Edge lines along the main road: broken across side-road mouths, solid on the unbroken side
		for sd_e: float in [-1.0, 1.0]:
			var has_minor := false
			for ri in rd.size():
				if ri in maj:
					continue
				if (rd[ri]["u"] as Vector2).dot(perp * sd_e) > 0.35:
					has_minor = true
					break
			if has_minor:
				var el := sd_e * (hw_m - 0.16)
				var sm := -R + 0.4
				while sm < R - 0.5:
					var sm2 := minf(sm + 0.65, R - 0.3)
					if sm2 > sm + 0.2:
						MeshLib._quad(stw, PM.call(sm, el - 0.06), PM.call(sm2, el - 0.06), PM.call(sm2, el + 0.06), PM.call(sm, el + 0.06), Vector3.UP)
					sm += 1.0
			elif hw_m > 3.4:
				var el := sd_e * (hw_m - 0.34)
				var sl := -R + 0.2
				while sl < R - 0.2:          # in 2 m pieces, so it can follow a bending road
					var sl2 := minf(sl + 2.0, R - 0.2)
					MeshLib._quad(stw, PM.call(sl, el - 0.07), PM.call(sl2, el - 0.07), PM.call(sl2, el + 0.07), PM.call(sl, el + 0.07), Vector3.UP)
					sl = sl2
	for ri in rd.size():
		var r: Dictionary = rd[ri]
		var u: Vector2 = r["u"]
		var hw: float = r["hw"]
		var f := -u
		var ns: Vector2 = JB.near_side(f, keep_left)
		var L := float(r["t"]) + 0.4
		if L + 0.35 > R:
			L = R - 0.35
		var ro: Vector2 = r.get("o", Vector2.ZERO)
		var P := func(along: float, lat: float) -> Vector3:
			return at.call(C + ro + u * along + ns * lat, 0.006)
		var is_minor := (not (ri in maj)) if not maj.is_empty() else (float(r["rank"]) < top_rank or (float(r["rank"]) == top_rank and int(r["route"]) == 0))
		if bool(b.get("signals", false)):
			# stop line across the inbound lane, solid centre line up to it
			MeshLib._quad(stw, P.call(L, 0.12), P.call(L + 0.3, 0.12), P.call(L + 0.3, hw - 0.15), P.call(L, hw - 0.15), Vector3.UP)
			var c_end := minf(L + 6.0, R - 0.15)
			if c_end > L + 0.5 and hw > 2.6:
				MeshLib._quad(stw, P.call(L, -0.05), P.call(c_end, -0.05), P.call(c_end, 0.05), P.call(L, 0.05), Vector3.UP)
		elif is_minor and band.is_empty():
			# give way: two broken lines 0.45 m apart across the inbound lane (minor roads only)
			for off in [0.0, 0.45]:
				var lat := 0.1
				while lat < hw - 0.15:
					var l2 := minf(lat + 0.6, hw - 0.15)
					MeshLib._quad(stw, P.call(L + off, lat), P.call(L + off + 0.15, lat), P.call(L + off + 0.15, l2), P.call(L + off, l2), Vector3.UP)
					lat += 0.9
			# Give-way triangle in the inbound lane when the rider approaches a main road from a side road: an
			# outline, base towards the junction (it was a filled arrow pointing the wrong way)
			if int(r["route"]) == -1 and hw > 2.2:
				_tri_su(stw, L + 2.2, L + 5.95, hw * 0.5, P)
		if sig:
			var pole2 := C + ro + u * (L + 0.7) + ns * (hw + 0.85)
			var p3 := Vector3(pole2.x, JB.height(world, b, pole2) + 0.08, pole2.y)
			var head := _signal(tl, lamps, p3, Vector3(u.x, 0, u.y))
			if int(r["route"]) != 0:
				(g["main"] as Array).append(head)
				(g["approaches"] as Array).append({"q": P.call(L, hw * 0.5), "a": Vector3(f.x, 0, f.y)})
			else:
				(g["side"] as Array).append(head)
	_box_yellows(b, lay)
	_commit(stw, _mats["white"])
	if sig:
		groups.append(g)
		_count("signal junction boxes")
	else:
		_count("junction boxes")

# ------------------------------------------------------------- box main roads (9 Dec 2026)
## The ribbon's dash pattern (road.gdshader): 9 m period; marks 6 m on a hazard warning stretch, else 3.4 m.
func _hazard_at(s: float) -> bool:
	for rr in world.junction_marks.get("hazard", []):
		if s >= float(rr[0]) and s <= float(rr[1]):
			return true
	return false

## Does the street at s carry double yellow lines (road.gd _surface_styles: by the stretch, else everywhere)?
func _street_yellows(s: float) -> bool:
	if not world.has_meta("street_yellows"):
		return true
	var y: PackedByteArray = world.get_meta("street_yellows")
	return y.is_empty() or y[clampi(int(s / world.spacing), 0, y.size() - 1)] > 0

## The marks of a dash pattern over a run of length `length` whose route distance is s0 + dir x (along the run):
## [[a0, a1], ...] along the run where fract(s / period) < duty (road.gdshader's own rule, so the marks carry on
## from the ribbon's).
static func _dash_spans(s0: float, dir: float, length: float, period: float, duty: float) -> Array:
	var out: Array = []
	var lo := minf(s0, s0 + dir * length)
	var hi := maxf(s0, s0 + dir * length)
	var m := floori(lo / period)
	while float(m) * period < hi:
		var x0 := maxf(float(m) * period, lo)
		var x1 := minf(float(m) * period + period * duty, hi)
		if x1 > x0 + 0.05:
			var a0 := (x0 - s0) / dir
			var a1 := (x1 - s0) / dir
			out.append([minf(a0, a1), maxf(a0, a1)])
		m += 1
	return out

## A painted strip from a0 to a1 along a polyline (cumulative lengths `arc`, a normal per point), o0..o1 out along
## the normal; H turns a ground point into the paint's 3D point.
static func _strip_along(st: SurfaceTool, pts: PackedVector2Array, arc: PackedFloat32Array, nrm: PackedVector2Array,
		a0: float, a1: float, o0: float, o1: float, H: Callable) -> void:
	var n := pts.size()
	if n < 2 or a1 <= a0 + 0.01:
		return
	var marks: Array = [a0]
	for k in n:
		if arc[k] > a0 + 0.01 and arc[k] < a1 - 0.01:
			marks.append(arc[k])
	marks.append(a1)
	var prev: Array = []
	var k := 0
	for mm in marks:
		var a: float = mm
		while k < n - 2 and arc[k + 1] < a:
			k += 1
		var f := clampf((a - arc[k]) / maxf(arc[k + 1] - arc[k], 1e-6), 0.0, 1.0)
		var p := pts[k].lerp(pts[k + 1], f)
		var nn := nrm[k].lerp(nrm[k + 1], f).normalized()
		var cur := [H.call(p + nn * o0), H.call(p + nn * o1)]
		if not prev.is_empty():
			MeshLib._quad(st, prev[0], cur[0], cur[1], prev[1], Vector3.UP)
		prev = cur

static func _arcs_of(pts: PackedVector2Array) -> PackedFloat32Array:
	var arc := PackedFloat32Array()
	for k in pts.size():
		arc.append(0.0 if k == 0 else arc[k - 1] + pts[k].distance_to(pts[k - 1]))
	return arc

## Where along a polyline (arc length) the point nearest p lies.
static func _arc_at(pts: PackedVector2Array, arc: PackedFloat32Array, p: Vector2) -> float:
	var best := 1e18
	var at_a := 0.0
	for k in pts.size() - 1:
		var ab := pts[k + 1] - pts[k]
		var t := clampf((p - pts[k]).dot(ab) / maxf(ab.length_squared(), 1e-9), 0.0, 1.0)
		var d := (pts[k] + ab * t).distance_squared_to(p)
		if d < best:
			best = d
			at_a = lerpf(arc[k], arc[k + 1], t)
	return at_a

## The outline of a give-way triangle (TSRGD 1023 as road.gdshader paints it on side roads: 3.75 m long, 1.5 m
## across the base, 0.17 m line) in road coordinates (s along, u across): base at s_base, point at s_apex. PS(s, u)
## gives the 3D point. The inner corners are mitred (offset towards the incentre), so nothing pokes out.
static func _tri_su(st: SurfaceTool, s_base: float, s_apex: float, uc: float, PS: Callable) -> void:
	var bl := Vector2(s_base, uc - 0.75)
	var br := Vector2(s_base, uc + 0.75)
	var ap := Vector2(s_apex, uc)
	var la := bl.distance_to(br)
	var lb := br.distance_to(ap)
	var lc := ap.distance_to(bl)
	var I := (bl * lb + br * lc + ap * la) / (la + lb + lc)
	var rin := absf((br - bl).cross(ap - bl)) / (la + lb + lc)
	var kf := maxf(rin - 0.17, 0.0) / maxf(rin, 1e-6)
	var vs := [bl, br, ap]
	var iv := [I + (bl - I) * kf, I + (br - I) * kf, I + (ap - I) * kf]
	for e in 3:
		var e1 := (e + 1) % 3
		var p0: Vector2 = vs[e]
		var p1: Vector2 = vs[e1]
		var q1: Vector2 = iv[e1]
		var q0: Vector2 = iv[e]
		MeshLib._quad(st, PS.call(p0.x, p0.y), PS.call(p1.x, p1.y), PS.call(q1.x, q1.y), PS.call(q0.x, q0.y), Vector3.UP)

## The markings of a box whose main road is not the route's own way through it (junction_box.gd main_band): the
## main road's centre line along its own smooth line from circle to circle, in step with the ribbon's dashes where
## one of its roads is the route; white edge lines along its real kerbs where the road has them; and at every other
## road a give-way line ALONG the main road's edge across that road's mouth - the double broken line over its
## approach half, the broken edge-of-carriageway line over its exit half (TSRGD 1003 / 1010, as road.gdshader paints
## an ordinary side road) - its centre line up to 1.2 m short of it, and on the route the give-way triangle 9 m
## back (side roads get theirs from road.gdshader, road.gd setting arm_gw_s from the same line).
func _box_main_road(stw: SurfaceTool, b: Dictionary, lay: Dictionary, band: Dictionary, at: Callable) -> void:
	var C: Vector2 = JB.centre(b)
	var R := float(b["r"])
	var rd: Array = lay["roads"]
	var pieces: Array = lay["pieces"]
	var pts: PackedVector2Array = band["pts"]
	var arc: PackedFloat32Array = band["arc"]
	var hws: PackedFloat32Array = band["hw"]
	var nrm: PackedVector2Array = band["nrm"]
	var n := pts.size()
	var total := float(band["length"])
	var ra: Dictionary = rd[int(band["a"])]
	var rb: Dictionary = rd[int(band["b"])]
	var on_tar := func(p: Vector2) -> bool:
		if p.distance_to(C) > R - 0.05:
			return false
		for pc in pieces:
			if Geometry2D.is_point_in_polygon(p, pc):
				return true
		return false
	var H := func(p: Vector2) -> Vector3:
		return at.call(p, 0.006)
	var s_in := float(lay.get("s_in", float(b["s"]) - R))
	var s_out := float(lay.get("s_out", float(b["s"]) + R))
	# 1) the main road's centre line: from the route's circle crossing on, in step with the ribbon's marks
	var s0 := 0.0
	var dir := 1.0
	var duty := 0.667
	var has_centre := minf(float(ra["hw"]), float(rb["hw"])) > 2.7
	if int(ra["route"]) != 0 or int(rb["route"]) != 0:
		var at_a := int(ra["route"]) != 0
		var rr: Dictionary = ra if at_a else rb
		var s_x := s_in if int(rr["route"]) < 0 else s_out
		var inward := 1.0 if int(rr["route"]) < 0 else -1.0       # route distance going in from that crossing
		duty = 0.667 if _hazard_at(s_x) else 0.38
		has_centre = has_centre and world.road_class_at(s_x) >= WorldData.ROAD_LOCAL
		if at_a:
			s0 = s_x
			dir = inward
		else:
			s0 = s_x + inward * total
			dir = -inward
	if has_centre:
		for sp in _dash_spans(s0, dir, total, 9.0, duty):
			_strip_along(stw, pts, arc, nrm, float(sp[0]), float(sp[1]), -0.06, 0.06, H)
	# 2) edge lines along the main road's real kerbs, where the road carries them (the ribbon's rule)
	var sb := float(b["s"])
	var town := world.zone_at(sb, -1.0) == WorldData.ZONE_TOWN or world.zone_at(sb, 1.0) == WorldData.ZONE_TOWN
	var rc := WorldData._rank_to_class(minf(float(ra["rank"]), float(rb["rank"])), minf(float(ra["hw"]), float(rb["hw"])))
	var hw_min := minf(float(ra["hw"]), float(rb["hw"]))
	var white := (not _street_yellows(sb) and hw_min > 2.6) if town else (rc >= WorldData.ROAD_MAIN_B and hw_min > 3.35)
	if white:
		for sd: float in [-1.0, 1.0]:
			var de := PackedFloat32Array()
			de.resize(n)
			for k in n:
				de[k] = -1.0
				var p0 := pts[k]
				if not on_tar.call(p0):
					continue
				var nn := nrm[k] * sd
				var hk := hws[k]
				var d := 0.5
				var inside := true
				while d < hk + 1.3:
					if not on_tar.call(p0 + nn * d):
						inside = false
						break
					d += 0.1
				if inside:
					continue          # tarmac all the way out: a mouth
				var lo := d - 0.1
				var hi := d
				for it in 6:
					var mid := (lo + hi) * 0.5
					if on_tar.call(p0 + nn * mid):
						lo = mid
					else:
						hi = mid
				d = lo
				var circ := (p0 + nn * (d + 0.06)).distance_to(C) > R - 0.12
				if circ:
					if d >= hk - 0.02:
						de[k] = hk         # the circle cuts it: trust the band (the ribbon's line meets it there)
				elif absf(d - hk) <= 0.6:
					de[k] = d
			for k in n - 1:
				if de[k] < 0.0 or de[k + 1] < 0.0:
					continue
				var a0 := pts[k] + nrm[k] * sd * (de[k] - 0.42)
				var a1 := pts[k] + nrm[k] * sd * (de[k] - 0.27)
				var b0 := pts[k + 1] + nrm[k + 1] * sd * (de[k + 1] - 0.42)
				var b1 := pts[k + 1] + nrm[k + 1] * sd * (de[k + 1] - 0.27)
				if not on_tar.call((a0 + b1) * 0.5):
					continue
				MeshLib._quad(stw, H.call(a0), H.call(b0), H.call(b1), H.call(a1), Vector3.UP)
	# 3) each other road: give-way line along the main road's edge, its centre line, the triangle
	for mi in band["minor"]:
		var r: Dictionary = rd[int(mi["ri"])]
		var u: Vector2 = r["u"]
		var q: Vector2 = r["q"]
		var hwm := float(r["hw"])
		var X: Vector2 = mi["x"]
		var sd := float(mi["side"])
		var lam := float(mi["lam"])
		var ept := PackedVector2Array()
		var enr := PackedVector2Array()
		var off: PackedFloat32Array = mi.get("off", PackedFloat32Array())    # the real kerbs either side (main_band)
		for k in n:
			var o := off[k] if k < off.size() else 0.0
			ept.append(pts[k] + nrm[k] * (sd * (hws[k] + o)))
			enr.append(nrm[k] * sd)
		var earc := _arcs_of(ept)
		var ax := _arc_at(ept, earc, X)
		var kx := clampi(JB._nearest_k(ept, X), 1, n - 2)
		var tg := (ept[kx + 1] - ept[kx - 1]).normalized()
		var ns: Vector2 = JB.near_side(-u, keep_left)
		var app_dir := 1.0 if tg.dot(ns) > 0.0 else -1.0       # the approach half lies this way along the edge
		var reach := hwm + 6.0
		for half in [1.0, -1.0]:
			var hd: float = app_dir * half
			var rows: Array = [[0.15, 0.35], [0.65, 0.85]] if (half > 0.0 or hwm <= 2.7) else [[0.15, 0.30]]
			for row in rows:
				var mid_o := (float(row[0]) + float(row[1])) * 0.5
				var ext := 0.0
				while ext < reach:
					var ae := ax + hd * (ext + 0.05)
					if ae < 0.0 or ae > earc[n - 1]:
						break
					var ki := earc.bsearch(ae) - 1
					ki = clampi(ki, 0, n - 2)
					var f := clampf((ae - earc[ki]) / maxf(earc[ki + 1] - earc[ki], 1e-6), 0.0, 1.0)
					var pe := ept[ki].lerp(ept[ki + 1], f) + enr[ki].lerp(enr[ki + 1], f).normalized() * mid_o
					if not on_tar.call(pe):
						break
					ext += 0.05
				var dk := 0.0
				var pitch := 0.9
				var mark := 0.56 if rows.size() == 2 else 0.6     # (road.gdshader: 0.62 of 0.9 m / 0.667 of 0.9 m)
				while dk + 0.15 < ext:
					var d0 := dk + 0.05
					var d1 := minf(dk + 0.05 + mark, ext)
					if d1 > d0 + 0.1:
						var aa := ax + hd * d0
						var ab := ax + hd * d1
						_strip_along(stw, ept, earc, enr, minf(aa, ab), maxf(aa, ab), float(row[0]), float(row[1]), H)
					dk += pitch
		# its centre line, up to 1.2 m short of the main road's edge
		var c_end := X + u * 1.2
		var c_len := lam - 1.2
		var is_route := int(r["route"]) != 0
		var s_cross := s_in if int(r["route"]) < 0 else s_out
		var draw_c := hwm > 2.7 and c_len > 0.3 and (not is_route or world.road_class_at(s_cross) >= WorldData.ROAD_LOCAL)
		if draw_c:
			var cp := PackedVector2Array([q, c_end])
			var cn := PackedVector2Array([Vector2(-u.y, u.x), Vector2(-u.y, u.x)])
			var ca := PackedFloat32Array([0.0, c_len])
			var spans: Array
			if is_route:
				var inw := 1.0 if int(r["route"]) < 0 else -1.0
				spans = _dash_spans(s_cross, inw, c_len, 9.0, 0.667 if _hazard_at(s_cross) else 0.38)
				# the line runs up to the give-way line: a last mark there if the pattern's gap fell on the end
				var last := 0.0
				for sp in spans:
					last = maxf(last, float(sp[1]))
				if c_len - last > 1.0:
					spans.append([maxf(last + 1.5, c_len - 3.0), c_len])
			else:
				# a side road's own marks are 4 m with 5 m gaps (road.gdshader); here they start at the inner end
				spans = []
				for sp in _dash_spans(0.0, 1.0, c_len, 9.0, 0.44):
					spans.append([c_len - float(sp[1]), c_len - float(sp[0])])
			for sp in spans:
				var a0 := clampf(float(sp[0]), 0.0, c_len)
				var a1 := clampf(float(sp[1]), 0.0, c_len)
				if a1 > a0 + 0.1:
					_strip_along(stw, cp, ca, cn, a0, a1, -0.06, 0.06, H)
		# the give-way triangle on the route, 9 m behind the outer line, in the lane that comes to the junction
		if is_route:
			var inw2 := 1.0 if int(r["route"]) < 0 else -1.0
			var s_line := s_cross + inw2 * (lam - 0.85)
			var s_base := s_line - inw2 * 9.0
			var s_apex := s_base - inw2 * 3.75
			var hw_t := float(_frame(s_base)["hw"])
			var clash := s_apex < 0.0 or s_apex > world.length or world.in_roundabout_stretch(s_base, 6.0) \
				or world.in_roundabout_stretch(s_apex, 6.0)
			for ob in world.junction_boxes:
				if is_same(ob, b):
					continue
				for sx in [s_base, s_apex]:
					var px := _P(sx, 0.0)
					if Vector2(px.x - float(ob["x"]), px.z - float(ob["z"])).length() < float(ob["r"]) + 1.0:
						clash = true
			if hw_t > 2.2 and not clash:
				var lane := _lane(inw2, hw_t)
				var uc := (float(lane[0]) + float(lane[1])) * 0.5
				# in the box the route's own line is the ridden curve of the turn: there the triangle is laid along the
				# road's straight leg (along the curve it came out skewed, Demo Loop km 13.67)
				var tdir := -u if int(r["route"]) < 0 else u
				var lat := Vector2(-tdir.y, tdir.x)
				var pb := _P(s_base, uc)
				var straight := Vector2(pb.x, pb.z).distance_to(C) < R + 2.0
				var PS := func(s: float, uu: float) -> Vector3:
					var p3 := _P(s, uu)
					if straight:
						var p2s := X + u * (0.85 + absf(s - s_line)) + lat * uu
						p3 = Vector3(p2s.x, p3.y, p2s.y)
					var p2 := Vector2(p3.x, p3.z)
					if p2.distance_to(C) < R:
						p3.y = JB.height(world, b, p2) + 0.018
					return p3
				_tri_su(stw, s_base, s_apex, uc, PS)

## Double yellow lines round a box's kerbs where the street carries them (the ribbon's stop at the circle).
func _box_yellows(b: Dictionary, lay: Dictionary) -> void:
	var sb := float(b["s"])
	if not (world.zone_at(sb, -1.0) == WorldData.ZONE_TOWN or world.zone_at(sb, 1.0) == WorldData.ZONE_TOWN):
		return
	if not _street_yellows(sb):
		return
	var i := clampi(int(sb / world.spacing), 0, world.route_n - 1)
	if float(world.route[i * WorldData.ROUTE_STRIDE + 5]) >= 0.5:
		return            # not a paved street
	if not _mats.has("kerb_yellow"):
		_mats["kerb_yellow"] = _paint(Color(0.80, 0.68, 0.26), 0.6)
	var sty := _st()
	var H := func(p: Vector2) -> Vector3:
		return Vector3(p.x, JB.height(world, b, p) + 0.018, p.y)
	for c in lay["corners"]:
		if not c.has("out"):
			continue
		var kerb: PackedVector2Array = c["kerb"]
		var outs: PackedVector2Array = c["out"]
		if kerb.size() < 2 or float(c.get("length", 0.0)) < 1.0:
			continue
		var inn := PackedVector2Array()
		for k in outs.size():
			inn.append(-outs[k])
		var ka := _arcs_of(kerb)
		for row in [[0.09, 0.18], [0.27, 0.36]]:
			_strip_along(sty, kerb, ka, inn, 0.0, ka[ka.size() - 1], float(row[0]), float(row[1]), H)
	_commit(sty, _mats["kerb_yellow"])

# ------------------------------------------------------------------------- signal junctions
func _signal_junction(g0: Dictionary, tl: Dictionary, lamps: Dictionary) -> void:
	var sj: float = g0["s"]
	var sa := sj - float(g0.get("d0", g0["d"]))
	var sb := sj + float(g0.get("d1", g0["d"]))
	# Each approach in its own frame: where the route turns at the junction the two approaches point
	# different ways (stop lines square to the road there, heads facing along it).
	var fra := _frame(sa)
	var frb := _frame(sb)
	var fa: Vector3 = fra["f"]
	var fb: Vector3 = frb["f"]
	var stw := _st()
	var la := _lane(1.0, float(fra["hw"]))
	var lb := _lane(-1.0, float(frb["hw"]))
	_patch(stw, sa - 0.3, sa, la[0], la[1])
	_patch(stw, sb, sb + 0.3, lb[0], lb[1])
	var near_side := -1.0 if keep_left else 1.0
	var g := {"state": "red", "t": 0.0, "approaches": [], "main": [], "side": [], "what": "junction %.2f km" % (sj / 1000.0)}
	if not tl.is_empty():
		for spot in [[sa - 0.4, near_side, fa], [sb + 0.4, -near_side, fb]]:
			var ff: Vector3 = spot[2]
			(g["main"] as Array).append(_signal_at(tl, lamps, spot[0], spot[1], -ff))
			(g["main"] as Array).append(_signal_at(tl, lamps, spot[0], spot[1], ff))
	g["approaches"] = [{"q": _P(sa, near_side * float(fra["hw"]) * 0.5), "a": fa},
		{"q": _P(sb, -near_side * float(frb["hw"]) * 0.5), "a": -fb}]
	# Each side road: a stop line across its inbound lane where the give-way line would be, and a
	# signal on the left of traffic coming out (on the right where traffic keeps right).
	for ai in g0["arms"]:
		var af := _arm_frame(world.junction_arms[int(ai)])
		if af.is_empty():
			continue
		var ahw: float = af["hw"]
		var c: Vector3 = af["centre"]
		var lat: Vector3 = af["lat"]
		var out: Vector3 = af["out"]
		var inb := 1.0 if keep_left else -1.0          # traffic coming in keeps to +lat (left) in the UK
		var y0 := c.y + 0.02
		var q0 := c + lat * inb * 0.08
		var q1 := c + lat * inb * (ahw - 0.12)
		q0.y = y0
		q1.y = y0
		MeshLib._quad(stw, q0, q1, q1 + out * 0.3, q0 + out * 0.3, Vector3.UP)
		if not tl.is_empty():
			var p := c + lat * inb * (float(af["reach_hi"] if inb > 0.0 else af["reach_lo"]) + 0.6) - out * 0.4
			p.y = _ground(p.x, p.z) - 0.03
			(g["side"] as Array).append(_signal(tl, lamps, p, out))
	_commit(stw, _mats["white"])
	if not tl.is_empty():
		groups.append(g)
	_count("signals")

## A side road's frame at its give-way distance: {centre, lat (+u: right looking out along the
## arm), out (along the arm, away from the main road), hw}.
func _arm_frame(arm: Dictionary) -> Dictionary:
	var cols := world.junction_cols
	var st := world.junction_stride
	var V := world.junction_verts
	var rows := int(arm["rows"])
	var o := int(arm["offset"])
	if rows < 3 or (o + rows * cols) * st > V.size():
		return {}
	var want := float(arm.get("gw_s", 4.0))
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
	var lat: Vector3 = (at.call(best, cmax) as Vector3) - (at.call(best, cmin) as Vector3)
	lat.y = 0
	var out: Vector3 = (at.call(best + 1, cmid) as Vector3) - centre
	out.y = 0
	# How far the tarmac really reaches each way at that row (a mouth flares wider than the street).
	var hi_c := cols - 2 if cmax == cols - 1 else 1
	var lo_c := 1 if hi_c == cols - 2 else cols - 2
	var e_hi: Vector3 = at.call(best, hi_c)
	var e_lo: Vector3 = at.call(best, lo_c)
	var hw := float(arm["hw"])
	return {"centre": centre, "lat": lat.normalized(), "out": out.normalized(), "hw": hw,
		"reach_hi": maxf(hw, Vector2(e_hi.x - centre.x, e_hi.z - centre.z).length()),
		"reach_lo": maxf(hw, Vector2(e_lo.x - centre.x, e_lo.z - centre.z).length())}

func _ground(x: float, z: float) -> float:
	var ij := Vector2i(int(floor(x / world.tile_size)), int(floor(z / world.tile_size)))
	if world.tile_exists(ij):
		world.load_tile_heights(ij)
	return world.height_at(x, z)

## A signal on the pavement at route distance s on `side` (-1 left, +1 right), facing `face`.
func _signal_at(tl: Dictionary, lamps: Dictionary, s: float, side: float, face: Vector3) -> Dictionary:
	var fr := _frame(s)
	var p: Vector3 = (fr["pos"] as Vector3) + (fr["r"] as Vector3) * side * (float(fr["hw"]) + 0.5)
	if world.pavement_at(_wrap(s), side):
		p.y = (fr["pos"] as Vector3).y + WorldData.KERB_H
	else:
		p.y = _ground(p.x, p.z) - 0.03      # on the verge
	return _signal(tl, lamps, p, face)

## One signal head on its pole (model +Z = the lenses) with its three lamps: {red, amber, green}.
func _signal(tl: Dictionary, lamps: Dictionary, p: Vector3, face: Vector3) -> Dictionary:
	var xf := Transform3D(_facing(face, SIGNAL_H), p)
	_model(tl, xf)
	var fz := Vector3(face.x, 0, face.z).normalized()
	var lb := Basis(Vector3.UP.cross(fz).normalized(), Vector3.UP, fz * 0.35)
	var head := {}
	var r := float(lamps.get("r", 0.03)) * SIGNAL_H
	for k in [["red", Color(1.0, 0.08, 0.05)], ["amber", Color(1.0, 0.55, 0.04)], ["green", Color(0.15, 1.0, 0.6)]]:
		var lp: Vector3 = xf * (lamps.get(k[0], Vector3.ZERO) as Vector3) + fz * 0.015
		head[k[0]] = _lamp(Transform3D(lb, lp), r, k[1], 7.0)
	_count("signal heads")
	return head

## Where the traffic light model's red, amber and green lenses are (model space: height 1, foot on
## the origin, lenses facing +Z): the area-weighted centres of the triangles whose texture is
## clearly red / amber / green, above the push-button box. Measured defaults if that fails.
static func _lamp_spots(mesh: Mesh) -> Dictionary:
	var out := {"red": Vector3(0, 0.849, 0.13), "amber": Vector3(0, 0.767, 0.13), "green": Vector3(0, 0.665, 0.13),
		"r": 0.028, "found": false}
	if mesh == null or mesh.get_surface_count() == 0:
		return out
	var mat := mesh.surface_get_material(0)
	var tex: Texture2D = null
	if mat is ShaderMaterial:
		tex = (mat as ShaderMaterial).get_shader_parameter("albedo_tex")
	elif mat is BaseMaterial3D:
		tex = (mat as BaseMaterial3D).albedo_texture
	if tex == null:
		return out
	var img := tex.get_image()
	if img == null:
		return out
	if img.is_compressed():
		img.decompress()
	var iw := img.get_width()
	var ih := img.get_height()
	var acc := {"red": [Vector3.ZERO, 0.0], "amber": [Vector3.ZERO, 0.0], "green": [Vector3.ZERO, 0.0]}
	for si in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(si)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if arr[Mesh.ARRAY_TEX_UV] == null:
			continue
		var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var idx := PackedInt32Array()
		if arr[Mesh.ARRAY_INDEX] != null:
			idx = arr[Mesh.ARRAY_INDEX]
		var n := idx.size() if not idx.is_empty() else vs.size()
		for t in range(0, n - 2, 3):
			var ia := idx[t] if not idx.is_empty() else t
			var ib := idx[t + 1] if not idx.is_empty() else t + 1
			var ic := idx[t + 2] if not idx.is_empty() else t + 2
			var cen := (vs[ia] + vs[ib] + vs[ic]) / 3.0
			if cen.y < 0.55 or cen.z < 0.0:
				continue
			var cu := (uv[ia] + uv[ib] + uv[ic]) / 3.0
			var col := img.get_pixel(clampi(int(fposmod(cu.x, 1.0) * iw), 0, iw - 1), clampi(int(fposmod(cu.y, 1.0) * ih), 0, ih - 1))
			var k := ""
			if col.r > 0.5 and col.g < 0.3 and col.b < 0.3 and col.r > col.g * 2.2:
				k = "red"
			elif col.r > 0.55 and col.g > 0.3 and col.g < 0.85 and col.b < 0.35 and col.r > col.g * 1.1:
				k = "amber"
			elif col.g > 0.35 and col.g > col.r * 1.4:
				k = "green"
			if k == "":
				continue
			var ar := ((vs[ib] - vs[ia]).cross(vs[ic] - vs[ia])).length() * 0.5 + 1e-9
			acc[k][0] = (acc[k][0] as Vector3) + cen * ar
			acc[k][1] = float(acc[k][1]) + ar
	var got := 0
	for k in acc:
		if float(acc[k][1]) > 0.0:
			out[k] = (acc[k][0] as Vector3) / float(acc[k][1])
			got += 1
	if got == 3:
		out["found"] = true
		out["r"] = clampf(absf((out["red"] as Vector3).y - (out["amber"] as Vector3).y) * 0.4, 0.01, 0.05)
	return out

## The Belisha beacon's globe (model space): centre and radius, from the vertices in its top 8%.
static func _globe(mesh: Mesh) -> Dictionary:
	if mesh == null:
		return {}
	var top := 0.0
	for si in mesh.get_surface_count():
		for v in (mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			top = maxf(top, v.y)
	var acc := Vector3.ZERO
	var n := 0
	for si in mesh.get_surface_count():
		for v in (mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			if v.y > top * 0.92:
				acc += v
				n += 1
	if n == 0:
		return {}
	var c := acc / n
	var r := 0.0
	for si in mesh.get_surface_count():
		for v in (mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			if v.y > top * 0.92:
				r = maxf(r, Vector2(v.x - c.x, v.z - c.z).length())
	c.y = top - r
	return {"c": c, "r": r}

# ------------------------------------------------------------------------- the lights
## Every ride frame: Belisha beacons flash; signals turn green as the rider arrives.
func update(pos: Vector3, fwd: Vector3, speed: float, dt: float) -> void:
	_time += dt
	# Painted text on the road (Label3D) shows only inside the revealed corridor in the holo style.
	var holo: bool = Settings.world_style == "holo"
	var reach := Settings.reveal_ahead + 4.0
	for lab in _bay_labels:
		(lab as Label3D).visible = not holo or (lab as Label3D).global_position.distance_to(pos) < reach
	var on := fmod(_time, 1.1) < 0.55       # about 55 flashes a minute
	for b in beacons:
		(b as MeshInstance3D).visible = on
	var f := Vector3(fwd.x, 0, fwd.z).normalized()
	var trigger := maxf(70.0, speed * 7.0)    # starts ~7 s out: green ~4.5 s before the stop line
	for g in groups:
		var arriving := false
		var near := false
		for ap in g["approaches"]:
			var a: Vector3 = ap["a"]
			if f.dot(a) < 0.6:
				continue
			var rel: Vector3 = (ap["q"] as Vector3) - pos
			rel.y = 0.0
			var d := rel.dot(a)
			if (rel - a * d).length() > 9.0:
				continue
			if d > -1.0 and d < trigger:
				arriving = true
			if d > -20.0 and d < 250.0:
				near = true
		var t: float = float(g["t"]) + dt
		var st: String = g["state"]
		var nxt := st
		match st:
			"red":
				if arriving:
					nxt = "side_amber" if not (g["side"] as Array).is_empty() else "red_amber"
			"side_amber":
				if t > 1.2:
					nxt = "red_amber"
			"red_amber":
				if t > 1.0:
					nxt = "green"
			"green":
				if not near:
					nxt = "amber"
			"amber":
				if t > 3.0:
					nxt = "red"
		if nxt != st:
			g["state"] = nxt
			t = 0.0
			_show(g)
			if _log:
				print("SIGNAL %d (%s): %s -> %s, rider %.0f m from its stop line at %.1f km/h" % [groups.find(g), g.get("what", ""),
					st, nxt, _dist(g, pos, f), speed * 3.6])
		g["t"] = t

var _log := OS.get_cmdline_user_args().has("--signal-log")   # testing: print every light change

## Metres from the rider to the nearest stop line ahead (for the test log).
func _dist(g: Dictionary, pos: Vector3, f: Vector3) -> float:
	var best := 1e9
	for ap in g["approaches"]:
		var a: Vector3 = ap["a"]
		if f.dot(a) < 0.6:
			continue
		var rel: Vector3 = (ap["q"] as Vector3) - pos
		rel.y = 0.0
		best = minf(best, absf(rel.dot(a)))
	return best

## Light the lamps for a group's state: main road heads, then the side roads' (the opposite phase).
func _show(g: Dictionary) -> void:
	var st: String = g["state"]
	for h in g["main"]:
		(h["red"] as MeshInstance3D).visible = st in ["red", "side_amber", "red_amber"]
		(h["amber"] as MeshInstance3D).visible = st in ["red_amber", "amber"]
		(h["green"] as MeshInstance3D).visible = st == "green"
	for h in g["side"]:
		(h["red"] as MeshInstance3D).visible = not (st in ["red", "side_amber"])
		(h["amber"] as MeshInstance3D).visible = st == "side_amber"
		(h["green"] as MeshInstance3D).visible = st == "red"

## For testing: each group's state ("red", "green" ...).
func states() -> Array:
	return groups.map(func(g): return g["state"])
