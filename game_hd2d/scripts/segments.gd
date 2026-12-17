extends RefCounted
## Route segments with personal records (PRs), a history of every finished ride, and ghost races.
## Stored per route in <world>/segments.json, which survives rebuilding the world:
##   {"segments": [{"id", "name", "start", "end", "attempts",
##                  "pr": {"time", "date", "power", "trace": [[t, d], ...]} or null,
##                  "history": [the same kind of entry for every finished ride, oldest first]}]}
## A segment is timed from the moment the rider crosses its start. Every finish is added to the
## history with its time-vs-distance trace; the fastest is also the PR.
## A segment is a race: crossing the start sends off up to FIELD ghosts, one replaying a past ride
## from each 20% band of your times (field_of), and Tracker.standings() says where you are among
## them and by how many seconds.
## Use via preload("res://scripts/segments.gd").

const FILE := "segments.json"
const FIELD := 5             # ghosts in a race
const MAX_HISTORY := 60      # past rides kept per segment (the best is never dropped)
const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
## The game's own timing of the climbs the builder detected (your best on each, for the HUD's climb
## card). Same format as segments.json; no ghost and no signs.
const CLIMB_FILE := "climb_bests.json"

static func load_for(world_dir: String, file := FILE) -> Array:
	var path := world_dir.path_join(file)
	if not FileAccess.file_exists(path):
		return []
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY or typeof(data.get("segments")) != TYPE_ARRAY:
		return []
	var out: Array = []
	for sg in data["segments"]:
		if typeof(sg) == TYPE_DICTIONARY and sg.has("start") and sg.has("end") and float(sg["end"]) > float(sg["start"]):
			out.append(sg)
	out.sort_custom(func(a, b): return float(a["start"]) < float(b["start"]))
	return out

static func save_for(world_dir: String, segs: Array, file := FILE) -> void:
	var f := FileAccess.open(world_dir.path_join(file), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"segments": segs}))

## A UK top-100 climb's world (world.json "climb") races its climb: a segment from the climb's foot to its
## summit is added to segments.json the first time (id "climb_<id>"), so it gets the START / SUMMIT
## gates, the warning signs, the race card and the ghosts of past ascents.
static func ensure_climb_segment(world) -> void:
	var c: Dictionary = world.climb_info
	if c.is_empty() or not c.has("start_s") or not c.has("end_s"):
		return
	var cid := "climb_" + str(c.get("id", ""))
	var segs := load_for(world.dir)
	for sg in segs:
		if str(sg.get("id", "")) == cid:
			return
	var sg := make(str(c.get("name", "Climb")), float(c["start_s"]), float(c["end_s"]))
	sg["id"] = cid
	segs.append(sg)
	save_for(world.dir, segs)

static func make(seg_name: String, start: float, end: float) -> Dictionary:
	return {"id": "%d%03d" % [int(Time.get_unix_time_from_system()), randi() % 1000], "name": seg_name,
		"start": snappedf(start, 0.1), "end": snappedf(end, 0.1), "attempts": 0, "pr": null}

## Segments for every climb the builder detected, named by category.
static func from_climbs(world: WorldData) -> Array:
	var out: Array = []
	var k := 1
	for c in world.climbs:
		out.append(make("Climb %d (%s, %.1f%%)" % [k, c["category"], float(c["avg_grade"]) * 100.0], float(c["start"]), float(c["end"])))
		k += 1
	return out

## The detected climbs as timed stretches, keeping the bests saved before. They're matched by where
## they start and end (within `tol` metres), because rebuilding a world can shift a climb a little.
## A climb that one of the rider's own segments already covers is left to that segment.
static func climbs_for(world: WorldData, saved: Array, user_segs: Array, tol := 150.0) -> Array:
	var out: Array = []
	var k := 0
	for c in world.climbs:
		k += 1
		var st := float(c["start"])
		var en := float(c["end"])
		var covered := false
		for sg in user_segs:
			if absf(float(sg["start"]) - st) <= tol and absf(float(sg["end"]) - en) <= tol:
				covered = true
		if covered:
			continue
		var entry := make("Climb %d · %s" % [k, c["category"]], st, en)
		for old in saved:
			if absf(float(old["start"]) - st) <= tol and absf(float(old["end"]) - en) <= tol:
				entry["pr"] = old.get("pr")
				entry["attempts"] = old.get("attempts", 0)
				entry["id"] = old.get("id", entry["id"])
				if old.has("history"):
					entry["history"] = old["history"]
				break
		out.append(entry)
	return out

static func length_of(sg: Dictionary) -> float:
	return float(sg["end"]) - float(sg["start"])

## Distance into the segment that the PR ride had covered after t seconds.
static func pr_distance_at(pr: Dictionary, t: float) -> float:
	var tr: Array = pr["trace"]
	if tr.is_empty():
		return 0.0
	for i in range(1, tr.size()):
		var b: Array = tr[i]
		if float(b[0]) >= t:
			var a: Array = tr[i - 1]
			var f := clampf((t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 1e-3), 0.0, 1.0)
			return lerpf(float(a[1]), float(b[1]), f)
	return float((tr[tr.size() - 1] as Array)[1])

## Time at which the PR ride reached distance d into the segment.
static func pr_time_at(pr: Dictionary, d: float) -> float:
	var tr: Array = pr["trace"]
	if tr.is_empty():
		return 0.0
	for i in range(1, tr.size()):
		var b: Array = tr[i]
		if float(b[1]) >= d:
			var a: Array = tr[i - 1]
			var f := clampf((d - float(a[1])) / maxf(float(b[1]) - float(a[1]), 1e-3), 0.0, 1.0)
			return lerpf(float(a[0]), float(b[0]), f)
	return float(pr["time"])

static func fmt_time(sec: float) -> String:
	var s := maxf(sec, 0.0)
	var m := int(s / 60.0)
	return "%d:%04.1f" % [m, s - m * 60.0]

## Every finished ride of a segment, oldest first: [{time, date, power, trace}]. A segment saved
## before rides were kept only has its best.
static func history_of(sg: Dictionary) -> Array:
	var h = sg.get("history")
	if typeof(h) == TYPE_ARRAY and not (h as Array).is_empty():
		return h
	if typeof(sg.get("pr")) == TYPE_DICTIONARY:
		return [sg["pr"]]
	return []

## Every finished ride with a time, fastest first (the menu's record table).
static func best_rides(sg: Dictionary) -> Array:
	var out: Array = []
	for r in history_of(sg):
		if typeof(r) == TYPE_DICTIONARY and r.has("time"):
			out.append(r)
	out.sort_custom(func(a, b): return float(a["time"]) < float(b["time"]))
	return out

## The past rides to race, fastest first: all of them up to FIELD. With more than that, the
## fastest ride of each 20% band of your times: your best, then the rides 20, 40, 60 and 80% of the
## way down the list, so the field runs from your best day to one of your slower ones.
static func field_of(sg: Dictionary) -> Array:
	var rides: Array = []
	for r in history_of(sg):
		if typeof(r) == TYPE_DICTIONARY and typeof(r.get("trace")) == TYPE_ARRAY and not (r["trace"] as Array).is_empty():
			rides.append(r)
	rides.sort_custom(func(a, b): return float(a["time"]) < float(b["time"]))
	if rides.size() <= FIELD:
		return rides
	var out: Array = []
	for k in FIELD:
		out.append(rides[int(floor(float(k) * rides.size() / FIELD))])
	return out

## "12 Oct" from a ride's saved date ("2026-10-12 18:40:02").
static func ride_label(ride: Dictionary) -> String:
	var d := str(ride.get("date", ""))
	if d.length() >= 10:
		var m := int(d.substr(5, 2))
		var day := int(d.substr(8, 2))
		if m >= 1 and m <= 12 and day >= 1:
			return "%d %s" % [day, MONTHS[m - 1]]
	return "Past ride"

## "1st", "2nd", "3rd", "4th"...
static func ordinal(n: int) -> String:
	if n % 100 >= 11 and n % 100 <= 13:
		return "%dth" % n
	return "%d%s" % [n, ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][n % 10]]


## Live timing during a ride.
class Tracker extends RefCounted:
	var world_dir := ""
	var segs: Array = []
	var active := -1            # index of the segment being timed, -1 = none
	var t := 0.0                # seconds since the segment start
	var d := 0.0                # metres into the segment
	var trace: Array = []
	var field: Array = []       # the past rides being raced on the active segment, fastest first
	var _energy := 0.0
	var _sample := 0.0
	var _prev_s := 0.0
	var _route_len := 0.0
	var _closed := false
	var _file := "segments.json"
	var keep: Array = []        # saved entries this ride does not time, written back with the rest

	func _init(dir: String, route_len: float, closed: bool, start_s: float, file := "segments.json") -> void:
		world_dir = dir
		_route_len = route_len
		_closed = closed
		_prev_s = start_s - 0.01
		_file = file
		segs = load("res://scripts/segments.gd").load_for(dir, file)

	func current() -> Dictionary:
		return segs[active] if active >= 0 else {}

	func has_pr() -> bool:
		return active >= 0 and typeof(segs[active].get("pr")) == TYPE_DICTIONARY

	## Seconds behind the PR at this point (negative = ahead).
	func gap() -> float:
		var pr: Dictionary = segs[active]["pr"]
		return t - load("res://scripts/segments.gd").pr_time_at(pr, d)

	## Seconds behind ghost i at this point of the segment (negative = ahead of it): your time so
	## far minus the time that ride took to get this far.
	func gap_to(i: int) -> float:
		return t - load("res://scripts/segments.gd").pr_time_at(field[i], d)

	## Route distance of ghost i (where that ride was after the same time).
	func ghost_s(i := 0) -> float:
		var sg: Dictionary = segs[active]
		var lib = load("res://scripts/segments.gd")
		return float(sg["start"]) + minf(lib.pr_distance_at(field[i], t), lib.length_of(sg))

	## Ghost i's speed (m/s) from its trace.
	func ghost_speed(i := 0) -> float:
		var lib = load("res://scripts/segments.gd")
		return maxf(0.0, lib.pr_distance_at(field[i], t + 0.5) - lib.pr_distance_at(field[i], maxf(t - 0.5, 0.0)))

	## True once ghost i has crossed the finish line.
	func ghost_done(i: int) -> bool:
		return t >= float(field[i]["time"])

	## The race as it stands, front of the road first: [{"ghost": index into field (-1 = you),
	## "gap": seconds you are behind that ghost (negative = it is behind you; 0 for you)}].
	func standings() -> Array:
		var out: Array = [{"ghost": -1, "gap": 0.0}]
		for i in field.size():
			out.append({"ghost": i, "gap": gap_to(i)})
		out.sort_custom(_ahead)
		return out

	static func _ahead(a: Dictionary, b: Dictionary) -> bool:
		if float(a["gap"]) != float(b["gap"]):
			return float(a["gap"]) > float(b["gap"])
		return int(a["ghost"]) > int(b["ghost"])

	## Advance one ride frame. Returns {} or an event: {"type": "start", ...} / {"type": "finish", ...}.
	func step(s: float, dt: float, power: float, v: float) -> Dictionary:
		var prev := _prev_s
		_prev_s = s
		var wrapped := _closed and s < prev - _route_len * 0.5
		var ev := {}
		if active >= 0:
			var sg: Dictionary = segs[active]
			var seg_len: float = float(sg["end"]) - float(sg["start"])
			t += dt
			_energy += power * dt
			d = seg_len if wrapped else clampf(s - float(sg["start"]), 0.0, seg_len + 50.0)
			_sample += dt
			if _sample >= 0.5:
				_sample = 0.0
				trace.append([snappedf(t, 0.01), snappedf(minf(d, seg_len), 0.1)])
			if d >= seg_len:
				# Finish: take back the overshoot past the line at the current speed.
				var finish_t := t - (d - seg_len) / maxf(v, 0.5) if not wrapped else t
				ev = _finish(finish_t, seg_len)
				active = -1
		if active < 0 and ev.is_empty():
			for i in segs.size():
				var st: float = float(segs[i]["start"])
				var crossed := (prev < st and s >= st) if not wrapped else (prev < st or s >= st)
				if crossed and s < float(segs[i]["end"]):
					active = i
					d = maxf(s - st, 0.0)
					t = d / maxf(v, 0.5)
					trace = [[0.0, 0.0]]
					_energy = 0.0
					_sample = 0.0
					field = load("res://scripts/segments.gd").field_of(segs[i])
					ev = {"type": "start", "name": segs[i]["name"], "pr": typeof(segs[i].get("pr")) == TYPE_DICTIONARY,
						"length": float(segs[i]["end"]) - st, "field": field.size()}
					break
		return ev

	## Finish line: add the ride to the segment's history (and make it the PR if it's the fastest),
	## save, and return the event with the final standings against the field that was raced.
	func _finish(time: float, seg_len: float) -> Dictionary:
		var lib = load("res://scripts/segments.gd")
		var sg: Dictionary = segs[active]
		var old = sg.get("pr")
		var had := typeof(old) == TYPE_DICTIONARY
		var best := not had or time < float(old["time"])
		var delta := time - float(old["time"]) if had else 0.0
		sg["attempts"] = int(sg.get("attempts", 0)) + 1
		var tr := trace.duplicate()
		tr.append([snappedf(time, 0.01), seg_len])
		var ride := {"time": snappedf(time, 0.01), "date": Time.get_datetime_string_from_system(false, true),
			"power": int(round(_energy / maxf(time, 1.0))), "trace": tr, "bike": Settings.bike_model}
		var result: Array = [{"ghost": -1, "gap": 0.0}]
		for i in field.size():
			result.append({"ghost": i, "gap": time - float(field[i]["time"])})
		result.sort_custom(_ahead)
		var hist: Array = (lib.history_of(sg) as Array).duplicate()
		hist.append(ride)
		while hist.size() > lib.MAX_HISTORY:
			# Drop the oldest ride, unless that is the best one.
			var fastest := INF
			for h in hist:
				fastest = minf(fastest, float(h["time"]))
			hist.remove_at(1 if float(hist[0]["time"]) <= fastest else 0)
		sg["history"] = hist
		if best:
			sg["pr"] = ride
		lib.save_for(world_dir, segs + keep, _file)
		return {"type": "finish", "name": sg["name"], "time": time, "delta": delta, "pr": best, "first": not had,
			"standings": result, "field": field.duplicate(), "length": seg_len,
			"start": float(sg["start"]), "end": float(sg["end"])}
