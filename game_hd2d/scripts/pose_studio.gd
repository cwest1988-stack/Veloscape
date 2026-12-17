extends Node3D
## Pose studio (test tool): the rider on the bike in every riding position, drawn from fixed cameras
## into one contact sheet per pose, plus joint-angle metrics. No world is loaded. This is how the
## rider rig is checked; it only uses Rider's debug API (debug_pose, debug_joints, debug_gaps,
## debug_info, debug_rest_pose).
##
## Run it with the wrapper (creates the folder, watchdog, reports script errors):
##     python tools/pose_shots.py --out <dir> [--bike all|giant_tcr,steel,...] [--rider meshy|classic]
##         [--poses hoods,wait,...] [--views side_r,rear,...] [--tile 640] [--markers]
##         [--zoom 2.5 --center 0,0.95,-0.5]
## (raw: godot --path game -- --pose-shots=<existing dir> --bike=.. --rider=.. --pose-list=..
##  --pose-views=.. --pose-tile=.. --pose-markers --pose-zoom=.. --pose-center=x,y,z)
##
## Output: <dir>/<bike>__<pose>.png (tiles in the order of --views, 3 per row) and
## <dir>/<bike>__metrics.json. Orthographic views are to scale on a 0.1 m / 0.5 m grid; the dark
## line is the ground (y = 0). Bike space: +X the rider's right, +Y up, -Z forward; the origin is on
## the ground under the bottom bracket.
##
## Poses (a name in --poses matches by prefix, so "stand" gives all four):
##   hoods_000/090/180/270  seated, hands on the brake hoods, right crank at 0/90/180/270 deg
##                          (0 = right pedal at the top, 90 = right pedal forward)
##   drops_090/270          seated, hands in the drops
##   climb_090/270          seated climbing, hands on the bar tops
##   stand_000/090/180/270  out of the saddle
##   tuck                   descending tuck, coasting with level cranks
##   coast                  seated, coasting with level cranks
##   corner                 coasting through a right-hand bend (leaning)
##   wait                   stopped: waiting to start
##   bike_090, bike_000     the bike alone (rider hidden), cranks level / upright, for bike checks
##   rest                   the body model's own bind pose (T-pose), bike hidden, for rig inspection
##   mix_stop_10/25/50/75, mix_drops_15/30/60, mix_tuck_50, mix_stand_30/60, mix_bend
##                          part-way poses, only when asked for ("--poses mix"): stopping, going to
##                          the drops / tuck, standing up, a tight bend with the bars turned

const GRID_SHADER := "
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform vec3 bg : source_color = vec3(0.60, 0.64, 0.70);
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 n = abs(normalize(cross(dFdx(wp), dFdy(wp))));
	vec2 p = n.x > 0.9 ? wp.zy : (n.y > 0.9 ? wp.xz : wp.xy);
	vec2 fw = max(fwidth(p), vec2(1e-5));
	vec2 g1 = abs(fract(p / 0.1 + 0.5) - 0.5) * 0.1 / fw;
	vec2 g5 = abs(fract(p / 0.5 + 0.5) - 0.5) * 0.5 / fw;
	float l1 = 1.0 - clamp(min(g1.x, g1.y), 0.0, 1.0);
	float l5 = 1.0 - clamp(min(g5.x, g5.y) - 0.4, 0.0, 1.0);
	vec3 c = mix(bg, bg * 0.9, l1);
	c = mix(c, bg * 0.72, l5);
	if (n.y < 0.5) {
		float gy = abs(wp.y) / max(fwidth(wp.y), 1e-5);
		c = mix(c, vec3(0.08, 0.08, 0.1), 1.0 - clamp(gy - 1.0, 0.0, 1.0));
	}
	ALBEDO = c;
}
"

const ALL_VIEWS := ["side_r", "side_l", "front", "rear", "top", "persp"]
## Extra perspective views (only when asked for with --views): camera offset from the centre.
## rear34 = behind and to the right, chase = straight behind and above like the ride camera,
## front34_l = in front to the rider's left.
const EXTRA_VIEWS := {"rear34": Vector3(2.3, 0.8, 3.2), "chase": Vector3(0.0, 1.15, 4.2),
	"rear34_l": Vector3(-2.3, 0.8, 3.2), "front34_l": Vector3(-2.5, 0.75, -3.1)}
const ALL_BIKES := ["supersix_54", "rb_road", "canyon_endurace", "kinesis_aithein"]   # the ones still installed (Settings.BIKE_MODELS)
const BONES_DRAWN := [["pelvis", "chest"], ["chest", "neck"], ["neck", "head"],
	["chest", "shoulder_r"], ["shoulder_r", "elbow_r"], ["elbow_r", "wrist_r"], ["wrist_r", "palm_r"],
	["chest", "shoulder_l"], ["shoulder_l", "elbow_l"], ["elbow_l", "wrist_l"], ["wrist_l", "palm_l"],
	["pelvis", "hip_r"], ["hip_r", "knee_r"], ["knee_r", "ankle_r"], ["ankle_r", "toe_r"],
	["pelvis", "hip_l"], ["hip_l", "knee_l"], ["knee_l", "ankle_l"], ["ankle_l", "toe_l"]]
const CONTACTS := ["bb", "saddle", "pedal_r", "pedal_l", "grip_r", "grip_l"]

var args := {}
var out_dir := ""
var tile := 640
var views: Array = []
var zoom := 1.0
var center := Vector3(0, 1.0, -0.09)
var markers := false
var rider: Rider
var _vps: Array = []       # [{name, vp, cam, label}]
var _marker_root: Node3D
var _mat_cache := {}

func _ready() -> void:
	# HD-2D fork: extra options through the environment (tools/pose_shots.py passes only its own), e.g.
	#   VELOSCAPE_POSE_EXTRA="--hd --hd-head=1.38 --crank-steps=8 --sprite-ids=view"
	# --hd: the sprite rider's proportions (rider.gd hd_proportions; --hd-head=N another head), --sprite-ids:
	# the ID-coded albedo (=view: the codes as plain colours), --crank-steps=N: the drawn crank's frames.
	var extra := OS.get_environment("VELOSCAPE_POSE_EXTRA").split(" ", false)
	for a in OS.get_cmdline_user_args() + extra:
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	out_dir = str(args.get("pose-shots", ""))
	tile = clampi(int(args.get("pose-tile", "640")), 240, 1600)
	zoom = clampf(float(args.get("pose-zoom", "1")), 0.3, 12.0)
	markers = args.has("pose-markers")
	if args.has("pose-center"):
		var c: PackedStringArray = str(args["pose-center"]).split(",")
		if c.size() == 3:
			center = Vector3(float(c[0]), float(c[1]), float(c[2]))
	views = ALL_VIEWS.duplicate()
	if args.has("pose-views"):
		views = []
		for v in str(args["pose-views"]).split(","):
			if v in ALL_VIEWS or EXTRA_VIEWS.has(v):
				views.append(v)
	_build_stage()
	_run.call_deferred()

func _build_stage() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.60, 0.64, 0.70)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.75, 0.78, 0.82)
	e.ambient_light_energy = 0.75
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.environment = e
	add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-50, 35, 0)
	key.light_energy = 1.0
	key.shadow_enabled = true
	add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-25, -150, 0)
	fill.light_energy = 0.45
	add_child(fill)
	var sh := Shader.new()
	sh.code = GRID_SHADER
	var gm := ShaderMaterial.new()
	gm.shader = sh
	# One backdrop per orthographic view (behind the subject, seen only by that view's camera) and
	# a ground plane for the top and perspective views.
	var defs := {
		"side_r": [Vector3(-3, 1, 0), Vector3(0, 0, 90), 1 << 10],
		"side_l": [Vector3(3, 1, 0), Vector3(0, 0, 90), 1 << 11],
		"front": [Vector3(0, 1, 3), Vector3(90, 0, 0), 1 << 12],
		"rear": [Vector3(0, 1, -3), Vector3(90, 0, 0), 1 << 13],
		"ground": [Vector3(0, -0.002, 0), Vector3(0, 0, 0), 1 << 14],
	}
	for k in defs:
		var d: Array = defs[k]
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(12, 12)
		mi.mesh = pm
		mi.material_override = gm
		mi.position = d[0]
		mi.rotation_degrees = d[1]
		mi.layers = d[2]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	var size := 2.3 / zoom
	for vname in views:
		var vp := SubViewport.new()
		vp.size = Vector2i(tile, tile)
		vp.msaa_3d = Viewport.MSAA_4X
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(vp)
		var cam := Camera3D.new()
		vp.add_child(cam)
		cam.near = 0.05
		cam.far = 40.0
		if vname == "persp" or EXTRA_VIEWS.has(vname):
			cam.fov = 34.0
			cam.cull_mask = 1 | (1 << 14)
			var off: Vector3 = EXTRA_VIEWS.get(vname, Vector3(2.5, 0.75, -3.1))
			cam.look_at_from_position(center + off / sqrt(zoom), center - Vector3(0, 0.12, 0), Vector3.UP)
		else:
			cam.projection = Camera3D.PROJECTION_ORTHOGONAL
			cam.size = size
			match vname:
				"side_r":
					cam.cull_mask = 1 | (1 << 10)
					cam.look_at_from_position(center + Vector3(8, 0, 0), center, Vector3.UP)
				"side_l":
					cam.cull_mask = 1 | (1 << 11)
					cam.look_at_from_position(center + Vector3(-8, 0, 0), center, Vector3.UP)
				"front":
					cam.cull_mask = 1 | (1 << 12)
					cam.look_at_from_position(center + Vector3(0, 0, -8), center, Vector3.UP)
				"rear":
					cam.cull_mask = 1 | (1 << 13)
					cam.look_at_from_position(center + Vector3(0, 0, 8), center, Vector3.UP)
				"top":
					cam.cull_mask = 1 | (1 << 14)
					cam.look_at_from_position(center + Vector3(0, 8, 0), center, Vector3.FORWARD)
		cam.current = true
		var cl := CanvasLayer.new()
		vp.add_child(cl)
		var lab := Label.new()
		lab.position = Vector2(8, 6)
		lab.add_theme_font_size_override("font_size", maxi(13, tile / 42))
		lab.add_theme_color_override("font_color", Color(0.05, 0.05, 0.08))
		cl.add_child(lab)
		_vps.append({"name": vname, "vp": vp, "cam": cam, "label": lab})

func _with(base: Dictionary, over: Dictionary) -> Dictionary:
	var d := base.duplicate()
	for k in over:
		d[k] = over[k]
	return d

## [name, animate() state, right crank angle (deg), stop]
func _pose_defs() -> Array:
	var base := {"cadence": 88.0, "coasting": false, "speed": 8.5, "curvature": 0.0, "effort": 0.75,
		"stand": 0.0, "tuck": 0.0, "drops": 0.0, "climb": 0.0}
	var out: Array = []
	for a in [0, 90, 180, 270]:
		out.append(["hoods_%03d" % a, base, a, 0.0])
	# (000 / 180 too: in the drops with a knee right up is where the thigh comes nearest the jersey)
	for a in [0, 90, 180, 270]:
		out.append(["drops_%03d" % a, _with(base, {"drops": 1.0, "speed": 11.5, "effort": 1.0}), a, 0.0])
	for a in [90, 270]:
		out.append(["climb_%03d" % a, _with(base, {"climb": 1.0, "speed": 4.5, "cadence": 75.0}), a, 0.0])
	for a in [0, 90, 180, 270]:
		out.append(["stand_%03d" % a, _with(base, {"stand": 1.0, "speed": 4.0, "cadence": 65.0, "effort": 1.3}), a, 0.0])
	out.append(["tuck", _with(base, {"tuck": 1.0, "coasting": true, "cadence": 0.0, "speed": 15.0, "effort": 0.0}), 90, 0.0])
	out.append(["coast", _with(base, {"coasting": true, "cadence": 0.0, "speed": 9.0, "effort": 0.0}), 90, 0.0])
	out.append(["corner", _with(base, {"coasting": true, "cadence": 0.0, "speed": 9.0, "effort": 0.0, "curvature": 0.03}), 90, 0.0])
	out.append(["wait", _with(base, {"coasting": true, "cadence": 0.0, "speed": 0.0, "effort": 0.0}), 60, 1.0])
	# The bike alone (rider hidden), cranks level then upright: for checking a bike model.
	out.append(["bike_090", base, 90, 0.0])
	out.append(["bike_000", base, 0, 0.0])
	out.append(["rest", base, 0, 0.0])
	# Part-way poses (only when asked for by name, "mix"): stopping / setting off at a quarter, a half
	# and three quarters, and going to the drops and into the tuck. For a rider with clips these are
	# where the clip and the solved pose are mixed.
	var stop_st := _with(base, {"coasting": true, "cadence": 0.0, "speed": 0.0, "effort": 0.0})
	for f in [10, 25, 50, 75]:
		out.append(["mix_stop_%02d" % f, stop_st, 60, f / 100.0])
	for f in [15, 30, 60]:
		out.append(["mix_drops_%02d" % f, _with(base, {"drops": f / 100.0, "speed": 11.5, "effort": 1.0}), 90, 0.0])
	out.append(["mix_tuck_50", _with(base, {"tuck": 0.5, "coasting": true, "cadence": 0.0, "speed": 15.0, "effort": 0.0}), 90, 0.0])
	for f in [30, 60]:
		out.append(["mix_stand_%02d" % f, _with(base, {"stand": f / 100.0, "speed": 4.0, "cadence": 65.0, "effort": 1.3}), 45, 0.0])
	out.append(["mix_bend", _with(base, {"speed": 6.0, "curvature": 0.07}), 90, 0.0])
	# Round the whole pedal stroke every 30 degrees, seated on the hoods, in the drops and out of the
	# saddle (only when asked for by name, "sweep"): for tools/kit_clip_check.py.
	for a in range(0, 360, 30):
		out.append(["sweep_hoods_%03d" % a, base, a, 0.0])
		out.append(["sweep_drops_%03d" % a, _with(base, {"drops": 1.0, "speed": 11.5, "effort": 1.0}), a, 0.0])
		out.append(["sweep_stand_%03d" % a, _with(base, {"stand": 1.0, "speed": 4.0, "cadence": 65.0, "effort": 1.3}), a, 0.0])
	return out

func _run() -> void:
	if out_dir == "" or not DirAccess.dir_exists_absolute(out_dir):
		push_error("pose studio: --pose-shots=<dir> must be an existing folder")
		get_tree().quit(1)
		return
	var bikes: Array = [Settings.bike_model]
	if args.has("bike"):
		bikes = ALL_BIKES.duplicate() if str(args["bike"]) == "all" else Array(str(args["bike"]).split(","))
	if args.has("rider"):
		Settings.rider_model = str(args["rider"])
	if args.has("pose-jersey"):
		Settings.jersey_color = str(args["pose-jersey"])
	if args.has("pose-helmet"):
		Settings.helmet_color = str(args["pose-helmet"])
	if args.has("pose-shorts"):
		Settings.shorts_color = str(args["pose-shorts"])
	if args.has("pose-shoes"):
		Settings.shoe_color = str(args["pose-shoes"])
	if args.has("pose-skin"):
		Settings.skin_tone = str(args["pose-skin"])
	if args.has("pose-frame"):
		Settings.frame_color = str(args["pose-frame"])
	if args.has("pose-height"):
		Settings.rider_height = float(args["pose-height"])
	if args.has("pose-wheels"):
		Settings.wheel_set = str(args["pose-wheels"])
	var want: Array = Array(str(args.get("pose-list", "")).split(",", false))
	var poses: Array = []
	for p in _pose_defs():
		var keep := want.is_empty() and not str(p[0]).begins_with("mix_") and not str(p[0]).begins_with("sweep_")
		for w in want:
			if str(p[0]).begins_with(str(w)):
				keep = true
		if keep:
			poses.append(p)
	var count := 0
	for b in bikes:
		Settings.bike_model = str(b)
		if rider != null:
			rider.queue_free()
			await get_tree().process_frame
		rider = Rider.new()
		# (a rider with clips: --pose-ik shows the solved pose where a clip would play)
		rider.debug_force_ik = args.has("pose-ik")
		rider.ghost = args.has("pose-ghost")   # the translucent look of a segment's ghost riders
		rider.hd_proportions = args.has("hd") or args.has("hd-head")
		if args.has("hd-head"):
			rider.hd_head = float(args["hd-head"])
		rider.crank_steps = int(args.get("crank-steps", "0"))
		var t_build := Time.get_ticks_usec()
		add_child(rider)
		print("POSE STUDIO: %s on %s built in %.0f ms" % [Settings.rider_model, b, (Time.get_ticks_usec() - t_build) / 1000.0])
		if args.has("sprite-ids"):
			rider.set_sprite_ids(true, str(args["sprite-ids"]) == "view")
		for w in rider.sprite_wheel_parents():
			print("POSE STUDIO wheel %s: spin %s under %s, hub %s, axis %s, radius %.3f (%.3f m, %.4f m/unit), rim %.2f m, %d meshes" % [
				w["which"], (w["spin"] as Node).name, (w["parent"] as Node).name, str(w["hub"]), str(w["axis"]),
				w["radius"], w["radius_m"], w["unit_m"], w["rim_m"], (w["meshes"] as Array).size()])
		await get_tree().process_frame
		if args.has("pose-bench"):
			_bench(str(b))
		var metrics := {"bike": b, "rider": Settings.rider_model, "info": _plain(rider.debug_info()), "poses": {}}
		for p in poses:
			var pname: String = p[0]
			if pname == "rest":
				if not rider.debug_rest_pose(false):
					continue
			elif pname.begins_with("bike_"):
				rider.debug_bike_only(float(p[2]))
			else:
				rider.debug_pose(p[1], float(p[2]), float(p[3]))
			var j: Dictionary = rider.debug_joints()
			var m := _metrics(j) if pname != "rest" else {}
			m["gaps_max_mm"] = _gap_max(rider.debug_gaps())
			if pname != "rest":
				# HD-2D: the cleat (ball of the grown shoe) against where the pedal wants it, and the growth facts
				for sd in ["r", "l"]:
					if j.has("ball_" + sd):
						m["cleat_err_%s_mm" % sd] = snappedf((j["ball_" + sd] as Vector3).distance_to(j["ballt_" + sd]) * 1000.0, 0.1)
				var hd: Dictionary = rider.debug_hd()
				if not hd.is_empty():
					m["hd"] = _plain(hd)
			metrics["poses"][pname] = {"metrics": m, "joints": _plain(j), "gaps_m": _plain(rider.debug_gaps())}
			if args.has("pose-dump") and not pname.begins_with("bike_"):
				rider.debug_skin_dump(out_dir.path_join("%s__%s.skin" % [b, pname]))
			if args.has("pose-dump-only"):
				count += 1
				continue
			_draw_markers(j)
			for v in _vps:
				(v["label"] as Label).text = "%s   %s / %s" % [v["name"], b, pname]
			if not _vps.is_empty() and pname != "rest":
				(_vps[0]["label"] as Label).text += "\n" + _summary(m)
			await get_tree().process_frame
			await get_tree().process_frame
			await RenderingServer.frame_post_draw
			_save_sheet(out_dir.path_join("%s__%s.png" % [b, pname]))
			count += 1
		var f := FileAccess.open(out_dir.path_join("%s__metrics.json" % b), FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify(metrics, "  "))
	print("POSE STUDIO DONE: %d sheets in %s" % [count, out_dir])
	get_tree().quit()

## --pose-bench: what one animate() call costs (ms), pedalling seated, out of the saddle, in the
## drops and stopped, each averaged over 400 calls of a ride at 60 frames a second.
func _bench(bike_name: String) -> void:
	var base := {"cadence": 88.0, "coasting": false, "speed": 8.5, "curvature": 0.0, "effort": 0.75,
		"stand": 0.0, "tuck": 0.0, "drops": 0.0, "climb": 0.0}
	var cases := [["seated", base], ["standing", _with(base, {"stand": 1.0, "cadence": 65.0})],
		["drops", _with(base, {"drops": 1.0, "speed": 11.5})],
		["stopped", _with(base, {"coasting": true, "cadence": 0.0, "speed": 0.0})]]
	var line := "POSE BENCH %s / %s:" % [Settings.rider_model, bike_name]
	for c in cases:
		for _i in 120:
			rider.animate(c[1], 1.0 / 60.0)   # settle into the position first
		var t0 := Time.get_ticks_usec()
		for _i in 400:
			rider.animate(c[1], 1.0 / 60.0)
		line += "  %s %.3f ms" % [c[0], (Time.get_ticks_usec() - t0) / 400000.0]
	print(line)

func _save_sheet(path: String) -> void:
	var n := _vps.size()
	if n == 0:
		return
	var cols := mini(3, n)
	var rows := int(ceil(float(n) / cols))
	var sheet := Image.create(tile * cols, tile * rows, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.2, 0.2, 0.22))
	for i in n:
		var img: Image = (_vps[i]["vp"] as SubViewport).get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		sheet.blit_rect(img, Rect2i(0, 0, tile, tile), Vector2i((i % cols) * tile, (i / cols) * tile))
	sheet.save_png(path)

# --------------------------------------------------------------------------- metrics
static func _ang(a: Vector3, b: Vector3, c: Vector3) -> float:
	return rad_to_deg((a - b).angle_to(c - b))

## Joint angles (degrees) and contact errors (metres) from the named joints (bike space).
func _metrics(j: Dictionary) -> Dictionary:
	var m := {}
	if not j.has("pelvis") or not j.has("chest"):
		return m
	var pelvis: Vector3 = j["pelvis"]
	var chest: Vector3 = j["chest"]
	var t := chest - pelvis
	m["torso_deg"] = snappedf(rad_to_deg(atan2(t.y, -t.z)), 0.1)             # above horizontal
	for sd in ["r", "l"]:
		if j.has("knee_" + sd):
			var hip: Vector3 = j["hip_" + sd]
			var knee: Vector3 = j["knee_" + sd]
			var ankle: Vector3 = j["ankle_" + sd]
			var toe: Vector3 = j["toe_" + sd]
			m["knee_" + sd] = snappedf(_ang(hip, knee, ankle), 0.1)             # 180 = straight leg
			m["hip_" + sd] = snappedf(rad_to_deg(t.angle_to(knee - hip)), 0.1)  # torso to thigh
			m["ankle_" + sd] = snappedf(_ang(knee, ankle, toe), 0.1)            # shin to foot
			m["foot_pitch_" + sd] = snappedf(rad_to_deg(atan2(ankle.y - toe.y, Vector2(toe.x - ankle.x, toe.z - ankle.z).length())), 0.1)
			m["knee_out_" + sd] = snappedf((knee.x - hip.x) * (1.0 if sd == "r" else -1.0), 0.001)
			m["thigh_len_" + sd] = snappedf(hip.distance_to(knee), 0.001)
			m["shin_len_" + sd] = snappedf(knee.distance_to(ankle), 0.001)
		if j.has("elbow_" + sd):
			var shoulder: Vector3 = j["shoulder_" + sd]
			var elbow: Vector3 = j["elbow_" + sd]
			var wrist: Vector3 = j["wrist_" + sd]
			m["shoulder_" + sd] = snappedf(rad_to_deg((-t).angle_to(elbow - shoulder)), 0.1)   # torso to upper arm
			m["elbow_" + sd] = snappedf(_ang(shoulder, elbow, wrist), 0.1)                     # 180 = straight arm
			if j.has("palm_" + sd) and j.has("grip_" + sd):
				m["grip_err_" + sd] = snappedf((j["palm_" + sd] as Vector3).distance_to(j["grip_" + sd]), 0.001)
	if j.has("saddle"):
		var sdl: Vector3 = j["saddle"]
		m["pelvis_above_saddle"] = snappedf(pelvis.y - sdl.y, 0.001)
		m["pelvis_ahead_of_saddle"] = snappedf(sdl.z - pelvis.z, 0.001)
		if j.has("bb"):
			m["saddle_height_bb"] = snappedf((sdl - (j["bb"] as Vector3)).length(), 0.001)
	# Lowest foot point in world space (after the bike's lean): below 0 is under the ground.
	var low := 99.0
	for k in ["toe_r", "toe_l", "ankle_r", "ankle_l"]:
		if j.has(k):
			low = minf(low, (rider.bike.global_transform * (j[k] as Vector3)).y)
	m["lowest_foot_y"] = snappedf(low, 0.001)
	m["bike_roll_deg"] = snappedf(rad_to_deg(-rider.bike.rotation.z), 0.1)
	return m

func _gap_max(g: Dictionary) -> float:
	var mx := 0.0
	for k in g:
		mx = maxf(mx, float(g[k]))
	return snappedf(mx * 1000.0, 0.1)

func _summary(m: Dictionary) -> String:
	if m.is_empty():
		return ""
	return "torso %s  knee R %s L %s  hip R %s L %s\nshoulder %s  elbow %s  grip err %s m  gaps %s mm" % [
		m.get("torso_deg", "-"), m.get("knee_r", "-"), m.get("knee_l", "-"), m.get("hip_r", "-"), m.get("hip_l", "-"),
		m.get("shoulder_r", "-"), m.get("elbow_r", "-"), m.get("grip_err_r", "-"), m.get("gaps_max_mm", "-")]

## JSON-friendly copy: vectors become [x, y, z] rounded to millimetres.
func _plain(d: Dictionary) -> Dictionary:
	var out := {}
	for k in d:
		var v = d[k]
		if v is Vector3:
			out[str(k)] = [snappedf(v.x, 0.001), snappedf(v.y, 0.001), snappedf(v.z, 0.001)]
		elif v is float:
			out[str(k)] = snappedf(v, 0.0001)
		elif v is bool or v is int or v is String:
			out[str(k)] = v
	return out

# --------------------------------------------------------------------------- markers
func _marker_mat(col: Color) -> StandardMaterial3D:
	if _mat_cache.has(col):
		return _mat_cache[col]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(col.r, col.g, col.b, 0.95)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.render_priority = 20
	m.vertex_color_use_as_albedo = false
	_mat_cache[col] = m
	return m

## Joint dots (red = right side, blue = left, white = centre line), the stick figure between them and
## contact points (yellow rings: bb, saddle, pedals, grips), drawn on top of everything.
func _draw_markers(j: Dictionary) -> void:
	if _marker_root != null:
		_marker_root.queue_free()
		_marker_root = null
	if not markers or j.is_empty():
		return
	_marker_root = Node3D.new()
	rider.bike.add_child(_marker_root)
	for k in j:
		var p: Vector3 = j[k]
		var is_contact: bool = k in CONTACTS
		var col := Color(1, 1, 1)
		if is_contact:
			col = Color(1.0, 0.85, 0.0)
		elif str(k).ends_with("_r"):
			col = Color(1.0, 0.15, 0.1)
		elif str(k).ends_with("_l"):
			col = Color(0.1, 0.35, 1.0)
		var mi := MeshInstance3D.new()
		if is_contact:
			var tm := TorusMesh.new()
			tm.inner_radius = 0.022
			tm.outer_radius = 0.03
			mi.mesh = tm
			mi.rotation_degrees = Vector3(0, 0, 90)
		else:
			var sm := SphereMesh.new()
			sm.radius = 0.014
			sm.height = 0.028
			sm.radial_segments = 10
			sm.rings = 5
			mi.mesh = sm
		mi.material_override = _marker_mat(col)
		mi.position = p
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_marker_root.add_child(mi)
	var pts := PackedVector3Array()
	for b in BONES_DRAWN:
		if j.has(b[0]) and j.has(b[1]):
			pts.append(j[b[0]])
			pts.append(j[b[1]])
	if pts.size() >= 2:
		var im := ImmediateMesh.new()
		im.surface_begin(Mesh.PRIMITIVE_LINES, _marker_mat(Color(0.1, 1.0, 0.3)))
		for p in pts:
			im.surface_add_vertex(p)
		im.surface_end()
		var li := MeshInstance3D.new()
		li.mesh = im
		li.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_marker_root.add_child(li)
