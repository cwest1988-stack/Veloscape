extends RefCounted
## Riding a JOURNEY: one long one-way route built as a chain of overlapping sections (builder/build_journey.py,
## worlds/<journey>/sNN/), ridden as ONE road with no stops (owner, 9 Dec 2026, the Coast to Coast: "i dont want it
## split, i want to be able to stop whenever and it remebers how far along route i was. do some clever loading as a
## i ride to make it work").
##
## main.gd loads the section the ride starts in as an ordinary world (its own nodes: terrain, road, scatter ...).
## This keeps the next one coming:
##   - PRELOAD_BEFORE metres before the end of the section being ridden, the next section is built on a worker thread
##     (WorldData + every scenery builder, into nodes that are not in the scene yet: none of the builders touch the
##     scene tree), so riding never stops for it;
##   - once built, its nodes go into the scene at its offset from the section being ridden (the sections share one
##     plane, each shifted by whole terrain tiles), and stream terrain / scenery / grass round the camera like the
##     ridden one. Each section draws only what it OWNS (WorldData.owns_s / owns_xz / draws_tile), so nothing is drawn
##     twice where the two overlap;
##   - at the cut (the end of the ridden section's own stretch) the rider carries on in the next section: route
##     distance maps across (s_next = own_lo_next + s - own_hi_this), main's nodes and world become the next
##     section's, and EVERYTHING moves by the offset so the section being ridden is always at the scene's origin
##     (float precision: a 218 km ride would otherwise end up ~100 km from it). The shader global `world_origin`
##     keeps patterns that are painted by world position from jumping at that moment (journey sections only;
##     0 for every other route);
##   - UNLOAD_AFTER metres into the new section the old one is freed, a few hundred nodes a frame.
## If the next section isn't ready at the cut (it should be, minutes earlier), the rider waits HOLD_BEFORE metres
## short of it with "Loading the road ahead" until it is.

const PRELOAD_BEFORE := 6000.0   # m before the end of the ridden section's own stretch: start building the next one
const UNLOAD_AFTER := 1500.0     # m into a section: free the section before it
const HOLD_BEFORE := 2.0         # m short of the cut where the rider waits if the next section isn't ready
const FREE_PER_FRAME := 120      # nodes freed per frame when a section goes
# main.gd's per-world nodes (its member variables of these names), swapped at the cut
const NODE_KEYS := ["terrain", "road", "water", "furniture", "road_props", "hd_industry", "hd_cars", "hd_forestry",
	"cover", "scatter", "rail_br", "crash_barriers", "xings", "roadworks", "seg_signs"]

const RoadProps := preload("res://scripts/road_props.gd")
const HdCars := preload("res://scripts/hd_cars.gd")
const HdForestry := preload("res://scripts/hd_forestry.gd")
const HdIndustry := preload("res://scripts/hd_industry.gd")
const Xings := preload("res://scripts/street_xings.gd")
const Furniture := preload("res://scripts/furniture.gd")
const RailBridges := preload("res://scripts/rail_bridges.gd")
const Barriers := preload("res://scripts/crash_barriers.gd")
const Roadworks := preload("res://scripts/roadworks.gd")
const SignLib := preload("res://scripts/segment_signs.gd")
const SegLib := preload("res://scripts/segments.gd")

class Section:
	var index := -1
	var dir := ""
	var world: WorldData = null
	var root: Node3D = null          # holds this section's nodes (null: main's own nodes, the section the ride began in)
	var nodes := {}                  # NODE_KEYS -> Node3D
	var offset := Vector3.ZERO       # where its nodes sit in the scene now
	var task := -1                   # WorkerThreadPool task building it (-1: none, or collected)
	var ok := false
	var error := ""
	var ms := 0                      # build time
	var parts := ""                  # build times per part, for the log
	var attached := false
	var discard := false             # the ride ended while it was building: free it once the build is done
	var sat: Texture2D = null        # its minimap picture, decoded on the worker
	var street := {}                 # its street map (HudPanels.MapView.decode_street), read on the worker

	func place(off: Vector3) -> void:
		offset = off
		if root != null:
			root.position = off
		else:
			for k in nodes:
				var n = nodes[k]
				if n != null and is_instance_valid(n):
					(n as Node3D).position = off

	## This section's offset in the journey's plane (x east, z south).
	func plane_off() -> Vector3:
		return Vector3(world.j_offset.x, 0.0, world.j_offset.y) if world != null else Vector3.ZERO

var m                            # main.gd
var cur: Section = null          # the section being ridden (always at the scene's origin)
var nxt: Section = null          # the next one: building, or in the scene ahead
var prev: Section = null         # the one just left (freed UNLOAD_AFTER into cur)
var info := {}                   # the journey's journey.json
var holding := false             # the rider is waiting at the cut for the next section
var overview: WorldData = null   # the whole journey as one route (journey.json profile + line): the HUD's elevation profile
var origin0 := Vector3.ZERO      # plane offset of the journey's first section: world_origin = cur's offset - this, so the
                                 # shaders' patterns come out the same whichever section a ride starts in
var _ctx := {}                   # what a background build needs
var _free_q: Array = []          # nodes still to free (stack)
var _zombies: Array = []         # sections still building that nobody wants any more
var _shots_left := 0             # testing (--jshot=<folder>): frames still to save after the cut
var _canopy_t := 0.0
var _shot_n := 0

## The ride has started in main's world, a journey section: take over main's nodes as the section being ridden.
func start(main) -> void:
	m = main
	WorldData.j_live.clear()
	WorldData.j_ready.clear()       # (cur's entry is made again from its terrain just below)
	cur = Section.new()
	cur.world = m.world
	cur.index = m.world.j_index
	cur.dir = m.current_dir
	for k in NODE_KEYS:
		cur.nodes[k] = m.get(k)
	cur.ok = true
	cur.attached = true
	cur.place(Vector3.ZERO)
	WorldData.j_live[cur.index] = cur.world
	# The same section as the last ride (main kept its world): its terrain chunks are still drawn, so they count as
	# ready again (else the next section, once in, would take them over before it has drawn them: holes ahead).
	for ij in (cur.nodes["terrain"] as Terrain).chunks:
		cur.world.mark_drawn(ij, true)
	var jf := cur.dir.get_base_dir().path_join("journey.json")
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(jf)) if FileAccess.file_exists(jf) else null
	info = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
	var secs: Array = info.get("sections", [])
	var o0: Array = secs[0].get("offset", []) if not secs.is_empty() else []
	origin0 = Vector3(float(o0[0]), 0.0, float(o0[1])) if o0.size() == 2 else cur.plane_off()
	_set_origin()
	overview = make_overview(info, jf.get_base_dir())
	var no_props: bool = m.args.has("no-road-props")
	_ctx = {
		"tex": m.tex, "lib": m.lib, "models": m.models, "preset": Settings.quality_preset(),
		"props_models": CustomModels.new() if no_props else m.models, "no_props": no_props,
		"keep_left": m.keep_left, "side": -1.0 if m.keep_left else 1.0,
	}
	print("Journey: %s, section %d of %d (%s), own stretch %.0f-%.0f m of its route, journey km %.2f" % [
		str(info.get("name", cur.world.journey.get("name", "?"))), cur.index + 1, cur.world.j_count, cur.dir.get_file(),
		cur.world.own_lo if is_finite(cur.world.own_lo) else 0.0,
		cur.world.own_hi if is_finite(cur.world.own_hi) else cur.world.length, cur.world.journey_d(m.s) / 1000.0])

## The whole journey as a WorldData with only a route (every 50 m: the plane's x / z and the height), for the HUD's
## elevation profile (null if journey.json has no profile).
static func make_overview(j: Dictionary, jdir: String) -> WorldData:
	var prof: Array = j.get("profile", [])
	var line: Array = j.get("line", [])
	if prof.size() < 2:
		return null
	var w := WorldData.new()
	w.dir = jdir + "#journey"
	w.name = str(j.get("name", "Journey"))
	w.closed = false
	w.spacing = float(prof[1][0]) - float(prof[0][0])
	w.route_n = prof.size()
	w.length = float(j.get("total", float(prof[-1][0])))
	var r := PackedFloat32Array()
	r.resize(w.route_n * WorldData.ROUTE_STRIDE)
	for i in w.route_n:
		var o := i * WorldData.ROUTE_STRIDE
		var xz: Array = line[i] if i < line.size() else [0.0, 0.0]
		r[o] = float(xz[0])
		r[o + 1] = float(prof[i][1])
		r[o + 2] = float(xz[1])
		r[o + 4] = 3.0
		r[o + 7] = float(prof[i][0])
	for i in w.route_n:      # gradient
		var a := maxi(i - 1, 0)
		var b := mini(i + 1, w.route_n - 1)
		r[i * WorldData.ROUTE_STRIDE + 3] = (r[b * WorldData.ROUTE_STRIDE + 1] - r[a * WorldData.ROUTE_STRIDE + 1]) / maxf(w.spacing * (b - a), 1.0)
	w.route = r
	w.set_meta("jdir", jdir)                 # the minimap (HudPanels.MapView.set_journey): the whole-route picture
	w.set_meta("map", j.get("map", {}))
	return w

## The journey distance (m from its start) where the rider is now.
func journey_d() -> float:
	return cur.world.journey_d(m.s) if cur != null else 0.0

func total() -> float:
	return float(info.get("total", cur.world.journey.get("total", 0.0))) if cur != null else 0.0

## Every frame of the ride (after the rider has moved): build, attach, cross the cut, free what is behind.
func tick() -> void:
	if cur == null:
		return
	var w := cur.world
	var last := w.j_index >= w.j_count - 1
	if nxt == null and not last and m.s > w.own_hi - PRELOAD_BEFORE:
		_begin_build()
	if nxt != null and not nxt.attached and nxt.task >= 0 and WorkerThreadPool.is_task_completed(nxt.task):
		WorkerThreadPool.wait_for_task_completion(nxt.task)
		nxt.task = -1
		if nxt.ok:
			_attach(nxt)
		else:
			push_warning("Journey: section %s failed to build: %s" % [nxt.dir, nxt.error])
			m.hud.toast("Could not load the next stretch of the journey (%s)" % nxt.error, 8.0)
			nxt = null
	if not last and m.s >= w.own_hi - HOLD_BEFORE * 0.5:
		if nxt != null and nxt.attached:
			if m.s >= w.own_hi:
				_switch()
		else:
			# not ready yet: wait just short of the cut (there is no road drawn beyond it in this section)
			m.s = w.own_hi - HOLD_BEFORE
			m.v = 0.0
			m.model.v = 0.0
			if not holding:
				holding = true
				print("Journey: holding at the cut (km %.2f), the next section isn't ready" % (journey_d() / 1000.0))
			m.overlay.text = "LOADING THE ROAD AHEAD..."
	if holding and (nxt == null or nxt.attached or last):
		holding = false
		m.overlay.text = ""
	if prev != null and m.s > cur.world.own_lo + UNLOAD_AFTER:
		_unload(prev)
		prev = null

## Every frame whatever the state: finish freeing sections, collect builds nobody wants.
func poll() -> void:
	if _shots_left > 0:          # testing: the frames drawn after the cut
		m._shot(str(m.args["jshot"]).path_join("cut%d_after_%d.png" % [_shot_n, 3 - _shots_left]), false)
		_shots_left -= 1
	for z in _zombies.duplicate():
		var sec: Section = z
		if sec.task < 0 or WorkerThreadPool.is_task_completed(sec.task):
			if sec.task >= 0:
				WorkerThreadPool.wait_for_task_completion(sec.task)
			sec.task = -1
			_zombies.erase(sec)
			if sec.root != null:
				_free_q.append(sec.root)
	_free_some()

## Stream terrain, scenery and grass round the camera in the other sections in the scene (main streams the ridden one).
func stream(cam_pos: Vector3, budget_ms: float) -> void:
	_canopy_t += m.get_process_delta_time()
	var canopy := _canopy_t > 1.0       # (main does its own section once a second too)
	if canopy:
		_canopy_t = 0.0
	for sec in [nxt, prev]:
		if sec == null or not (sec as Section).attached:
			continue
		var se: Section = sec
		var lc := cam_pos - se.offset
		(se.nodes["cover"] as GroundCover).update(s_in(se))
		(se.nodes["terrain"] as Terrain).update(lc, budget_ms)
		(se.nodes["scatter"] as Scatter).update(lc, budget_ms)
		if canopy:
			(se.nodes["terrain"] as Terrain).set_canopy_for_distance(lc)

## Signals and crossings of the other sections react to the rider too.
func update_xings(rider_pos: Vector3, fwd: Vector3, v: float, dt: float) -> void:
	for sec in [nxt, prev]:
		if sec != null and (sec as Section).attached:
			(sec as Section).nodes["xings"].update(rider_pos - (sec as Section).offset, fwd, v, dt)

## The rider's route distance in another loaded section.
func s_in(sec: Section) -> float:
	if sec == nxt:
		return sec.world.own_lo + (m.s - cur.world.own_hi)
	if sec == prev:
		return sec.world.own_hi + (m.s - cur.world.own_lo)
	return m.s

func set_season(season: float) -> void:
	for sec in [nxt, prev]:
		if sec != null and (sec as Section).attached:
			((sec as Section).nodes["cover"] as GroundCover).season = season

## The ride is over (finish, back to the menu, another route): the other sections go; main keeps the ridden one.
func stop() -> void:
	for sec in [nxt, prev]:
		if sec != null:
			_unload(sec)
	nxt = null
	prev = null
	if cur != null:              # the ridden section's map pictures (the HUD keeps its own hold on them while it shows them)
		UIWidgets.MiniMap.sat_cache.erase(cur.dir)
		HudPanels.MapView.street_cache.erase(cur.dir)
	if holding:
		m.overlay.text = ""
	holding = false
	var keep = WorldData.j_ready.get(cur.index) if cur != null else null
	WorldData.j_live.clear()
	WorldData.j_ready.clear()
	if cur != null:
		WorldData.j_live[cur.index] = cur.world
		if keep != null:
			WorldData.j_ready[cur.index] = keep

# ------------------------------------------------------------------------------------------------ building
func _begin_build() -> void:
	var nd = cur.world.journey.get("next")
	if nd == null or str(nd) == "":
		return
	nxt = Section.new()
	nxt.dir = cur.dir.get_base_dir().path_join(str(nd))
	nxt.index = cur.index + 1
	nxt.task = WorkerThreadPool.add_task(_build.bind(nxt, _ctx), false, "journey section %s" % str(nd))
	print("Journey: building section %d (%s) in the background, %.0f m before the cut" % [nxt.index + 1, str(nd),
		cur.world.own_hi - m.s])

## On a worker thread: the section's world and every builder main runs at load, into nodes not in the scene.
func _build(sec: Section, c: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var t := t0
	var parts: PackedStringArray = []
	var w := WorldData.new()
	if not w.load_world(sec.dir):
		sec.error = "could not read %s" % sec.dir
		return
	sec.world = w
	parts.append("world %d" % (Time.get_ticks_msec() - t))
	# no farm fields where the map has water, parks / gardens or built-up land, as main._load_world (9 Dec 2026)
	t = Time.get_ticks_msec()
	preload("res://scripts/hd_grass.gd").mark_farmland(w)
	parts.append("fields %d" % (Time.get_ticks_msec() - t))
	var root := Node3D.new()
	root.name = "JourneySection%02d" % w.j_index
	sec.root = root
	var terrain := Terrain.new()
	var road := Road.new()
	var water := Water.new()
	var road_props: Node3D = RoadProps.new()
	var hd_cars: Node3D = HdCars.new()
	var hd_forestry: Node3D = HdForestry.new()
	var hd_industry: Node3D = HdIndustry.new()
	var xings: Node3D = Xings.new()
	var furniture: Node3D = Furniture.new()
	var scatter := Scatter.new()
	var cover := GroundCover.new()
	var rail_br: Node3D = RailBridges.new()
	var barriers: Node3D = Barriers.new()
	var roadworks: Node3D = Roadworks.new()
	var seg_signs: Node3D = SignLib.new()
	sec.nodes = {"terrain": terrain, "road": road, "water": water, "furniture": furniture, "road_props": road_props,
		"hd_industry": hd_industry, "hd_cars": hd_cars, "hd_forestry": hd_forestry, "cover": cover, "scatter": scatter,
		"rail_br": rail_br, "crash_barriers": barriers, "xings": xings, "roadworks": roadworks, "seg_signs": seg_signs}
	for n in [terrain, road, water, road_props, hd_cars, hd_forestry, hd_industry, xings, furniture, scatter, cover,
			rail_br, barriers, roadworks, seg_signs]:
		root.add_child(n)
	var tex: SharedTextures = c["tex"]
	var lib: MeshLib = c["lib"]
	var preset: Dictionary = c["preset"]
	t = Time.get_ticks_msec()
	terrain.setup(w, preset, tex.terrain_params())
	road.build(w, tex)
	parts.append("road %d" % (Time.get_ticks_msec() - t))
	t = Time.get_ticks_msec()
	water.build(w, tex)
	furniture.build(w, lib, tex)
	parts.append("furniture %d" % (Time.get_ticks_msec() - t))
	t = Time.get_ticks_msec()
	road_props.build(w, c["props_models"])
	hd_industry.build(w)
	hd_cars.build(w, lib)
	hd_forestry.build(w)
	parts.append("road props %d" % (Time.get_ticks_msec() - t))
	t = Time.get_ticks_msec()
	cover.setup(w, tex, c["models"], preset)
	scatter.setup(w, lib, preset)
	var side: float = c["side"]
	if w.lane_side != side:
		w.prepare_line(side)
	parts.append("cover + scatter + line %d" % (Time.get_ticks_msec() - t))
	t = Time.get_ticks_msec()
	rail_br.build(w, lib, tex)
	barriers.build(w, lib, tex)
	xings.tarmac_mat = road.plain_mat
	xings.build(w, c["props_models"], bool(c["keep_left"]))
	if bool(c["no_props"]):
		roadworks.build(null, null, lib, tex)
	else:
		roadworks.build(w, c["models"], lib, tex)
	seg_signs.build(w, SegLib.load_for(sec.dir, "segments.json"), lib, tex, bool(c["keep_left"]))
	parts.append("crossings + signs %d" % (Time.get_ticks_msec() - t))
	t = Time.get_ticks_msec()
	sec.sat = _decode_satellite(sec.dir)
	if not ("--map-satellite" in OS.get_cmdline_user_args()):
		sec.street = HudPanels.MapView.decode_street(sec.dir)
	parts.append("map pictures %d" % (Time.get_ticks_msec() - t))
	sec.ms = Time.get_ticks_msec() - t0
	sec.parts = ", ".join(parts)
	sec.ok = true

## (worker) The section's minimap picture, ready to draw (UIWidgets.MiniMap.sat_cache), or null.
static func _decode_satellite(dir: String) -> Texture2D:
	var jp := dir.path_join("satellite.json")
	if not FileAccess.file_exists(jp):
		return null
	var mm = JSON.parse_string(FileAccess.get_file_as_string(jp))
	if typeof(mm) != TYPE_DICTIONARY:
		return null
	var img := Image.new()
	if img.load_jpg_from_buffer(FileAccess.get_file_as_bytes(dir.path_join(str(mm.get("file", "satellite.jpg"))))) != OK:
		return null
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## Main thread: the built section goes into the scene where it lies from the ridden one.
func _attach(sec: Section) -> void:
	var t0 := Time.get_ticks_usec()
	m.add_child(sec.root)
	sec.place(sec.plane_off() - cur.plane_off() + cur.offset)
	sec.attached = true
	WorldData.j_live[sec.index] = sec.world
	if sec.sat != null:
		UIWidgets.MiniMap.sat_cache[sec.dir] = sec.sat
	if not sec.street.is_empty():
		HudPanels.MapView.street_cache[sec.dir] = sec.street
	var fur = sec.nodes["furniture"]
	if m.sky != null:
		m.sky.night_changed.connect(fur.set_night)
		fur.set_night(m.sky.night_k)
	(sec.nodes["cover"] as GroundCover).season = (m.cover as GroundCover).season
	if Settings.lite:
		for k in ["furniture", "road_props", "xings", "seg_signs"]:
			m._lite_ranges(sec.nodes[k], 140.0)      # (main.LITE_RANGE)
	print("Journey: section %d (%s) built off the main thread in %d ms (%s); into the scene in %.1f ms, %.0f m before the cut" % [
		sec.index + 1, sec.dir.get_file(), sec.ms, sec.parts, (Time.get_ticks_usec() - t0) / 1000.0, cur.world.own_hi - m.s])

# ------------------------------------------------------------------------------------------------ the cut
func _switch() -> void:
	if m.args.has("jshot"):      # testing: the last frame drawn before the cut (then 3 after it, in poll)
		_shot_n += 1
		DirAccess.make_dir_recursive_absolute(str(m.args["jshot"]))
		m._shot(str(m.args["jshot"]).path_join("cut%d_before.png" % _shot_n), false)
		_shots_left = 3
	var a := cur
	var b := nxt
	var d := b.plane_off() - a.plane_off()      # where b's frame sat in a's
	var s_new: float = b.world.own_lo + (float(m.s) - a.world.own_hi)
	if prev != null:                             # (short sections: the one before is still here)
		_unload(prev)
		prev = null
	a.place(a.offset - d)
	b.place(b.offset - d)                        # = the origin
	for k in NODE_KEYS:
		m.set(k, b.nodes[k])
	m.world = b.world
	m.current_dir = b.dir
	m.s = s_new
	cur = b
	nxt = null
	prev = a
	_set_origin()
	m._journey_switched(-d)
	print("Journey: crossed into section %d (%s) at journey km %.2f; the scene moved %.0f, %.0f m" % [b.index + 1,
		b.dir.get_file(), journey_d() / 1000.0, -d.x, -d.z])

func _set_origin() -> void:
	var o := (cur.plane_off() - origin0) if cur != null else Vector3.ZERO
	RenderingServer.global_shader_parameter_set("world_origin", Vector2(o.x, o.z))

# ------------------------------------------------------------------------------------------------ freeing
func _unload(sec: Section) -> void:
	WorldData.j_live.erase(sec.index)
	WorldData.j_ready.erase(sec.index)
	UIWidgets.MiniMap.sat_cache.erase(sec.dir)
	HudPanels.MapView.street_cache.erase(sec.dir)
	if sec.task >= 0 and not WorkerThreadPool.is_task_completed(sec.task):
		sec.discard = true
		_zombies.append(sec)        # still building: freed by poll() once its worker is done
		return
	if sec.task >= 0:
		WorkerThreadPool.wait_for_task_completion(sec.task)
		sec.task = -1
	var sc = sec.nodes.get("scatter")
	if sc != null and is_instance_valid(sc):
		(sc as Scatter).clear()       # (waits for its tile jobs)
	if sec.root != null:
		_free_q.append(sec.root)
	else:
		for k in sec.nodes:
			var n = sec.nodes[k]
			if n != null and is_instance_valid(n):
				_free_q.append(n)
	sec.nodes = {}
	print("Journey: section %d (%s) let go" % [sec.index + 1, sec.dir.get_file()])

## Free a few nodes a frame, deepest first (a leaf goes at once and leaves its parent).
func _free_some() -> void:
	var budget := FREE_PER_FRAME
	while budget > 0 and not _free_q.is_empty():
		var n = _free_q.back()
		if not is_instance_valid(n):
			_free_q.pop_back()
			continue
		var nn := n as Node
		if nn.get_child_count() > 0:
			_free_q.append(nn.get_child(nn.get_child_count() - 1))
			continue
		_free_q.pop_back()
		nn.free()
		budget -= 1
