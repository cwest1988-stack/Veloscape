class_name Workouts
extends RefCounted
## Structured workouts. Steps are [duration_s, start_frac, end_frac, label] where fractions are of FTP
## (negative fraction = free ride / SIM mode for that step). Also imports Zwift .zwo files.

static func builtin() -> Array:
	return [
		{"name": "Endurance 45", "desc": "Steady zone 2", "steps": [
			[300, 0.50, 0.68, "Warm up"], [2100, 0.68, 0.68, "Endurance"], [300, 0.60, 0.45, "Cool down"]]},
		{"name": "Sweet Spot 3x10", "desc": "3 x 10 min at 90% FTP", "steps": _sweet_spot()},
		{"name": "VO2 Max 5x3", "desc": "5 x 3 min at 115% FTP", "steps": _repeats(720, 5, 180, 1.15, 180, 0.5, 480)},
		{"name": "Over-Unders 3x9", "desc": "Alternating 95% / 105% FTP", "steps": _over_unders()},
		{"name": "Ramp Test", "desc": "+6% FTP each minute until you stop. FTP = 75% of best 1-min power.", "steps": _ramp(), "ramp_test": true},
	]

static func _sweet_spot() -> Array:
	var s: Array = [[600, 0.50, 0.75, "Warm up"]]
	for i in 3:
		s.append([600, 0.90, 0.90, "Sweet spot %d/3" % (i + 1)])
		if i < 2:
			s.append([240, 0.55, 0.55, "Recover"])
	s.append([420, 0.60, 0.45, "Cool down"])
	return s

static func _repeats(warm: int, n: int, on_s: int, on_p: float, off_s: int, off_p: float, cool: int) -> Array:
	var s: Array = [[warm, 0.5, 0.75, "Warm up"]]
	for i in n:
		s.append([on_s, on_p, on_p, "Interval %d/%d" % [i + 1, n]])
		s.append([off_s, off_p, off_p, "Recover"])
	s.append([cool, 0.6, 0.45, "Cool down"])
	return s

static func _over_unders() -> Array:
	var s: Array = [[600, 0.5, 0.75, "Warm up"]]
	for i in 3:
		for k in 3:
			s.append([120, 0.95, 0.95, "Under %d/3" % (i + 1)])
			s.append([60, 1.05, 1.05, "Over %d/3" % (i + 1)])
		if i < 2:
			s.append([300, 0.55, 0.55, "Recover"])
	s.append([420, 0.6, 0.45, "Cool down"])
	return s

static func _ramp() -> Array:
	var s: Array = [[300, 0.40, 0.55, "Warm up"]]
	for i in 30:
		var p := 0.5 + 0.06 * i
		s.append([60, p, p, "Ramp %d%%" % int(round(p * 100))])
	return s

## Loads every .zwo file in a folder (free workouts are easy to find online).
static func load_zwo_folder(folder: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(folder)
	if d == null:
		return out
	for f in d.get_files():
		if f.to_lower().ends_with(".zwo"):
			var w := parse_zwo(folder.path_join(f))
			if not w.is_empty():
				out.append(w)
	return out

static func parse_zwo(path: String) -> Dictionary:
	var xp := XMLParser.new()
	if xp.open(path) != OK:
		return {}
	var steps: Array = []
	var wname := path.get_file().get_basename()
	var desc := ""
	var reading := ""
	while xp.read() == OK:
		var t := xp.get_node_type()
		if t == XMLParser.NODE_ELEMENT:
			var tag := xp.get_node_name()
			reading = tag
			var a := {}
			for i in xp.get_attribute_count():
				a[xp.get_attribute_name(i).to_lower()] = xp.get_attribute_value(i)
			var dur := int(float(a.get("duration", "0")))
			match tag:
				"Warmup", "Cooldown", "Ramp":
					steps.append([dur, float(a.get("powerlow", "0.5")), float(a.get("powerhigh", "0.75")), tag])
				"SteadyState":
					var p := float(a.get("power", "0.7"))
					steps.append([dur, p, p, "Steady"])
				"FreeRide", "MaxEffort":
					steps.append([dur, -1.0, -1.0, "Free ride"])
				"IntervalsT":
					var reps := int(a.get("repeat", "1"))
					for r in reps:
						var on_p := float(a.get("onpower", "1.0"))
						var off_p := float(a.get("offpower", "0.5"))
						steps.append([int(float(a.get("onduration", "60"))), on_p, on_p, "On %d/%d" % [r + 1, reps]])
						steps.append([int(float(a.get("offduration", "60"))), off_p, off_p, "Off"])
		elif t == XMLParser.NODE_TEXT:
			if reading == "name":
				wname = xp.get_node_data().strip_edges()
			elif reading == "description":
				desc = xp.get_node_data().strip_edges()
		elif t == XMLParser.NODE_ELEMENT_END:
			reading = ""
	if steps.is_empty():
		return {}
	return {"name": wname, "desc": desc, "steps": steps}


class Session:
	var def: Dictionary
	var steps: Array
	var elapsed := 0.0
	var intensity := 1.0
	var total := 0.0

	func _init(d: Dictionary) -> void:
		def = d
		steps = d["steps"]
		for s in steps:
			total += float(s[0])

	func current() -> Dictionary:
		var t := 0.0
		for i in steps.size():
			var st: Array = steps[i]
			var dur := float(st[0])
			if elapsed < t + dur:
				var f := (elapsed - t) / maxf(dur, 1.0)
				var frac := lerpf(float(st[1]), float(st[2]), f)
				return {"index": i, "label": st[3], "frac": frac, "remaining": t + dur - elapsed,
					"free": float(st[1]) < 0.0, "next": steps[i + 1] if i + 1 < steps.size() else null}
			t += dur
		return {"index": steps.size(), "label": "Done", "frac": -1.0, "remaining": 0.0, "free": true, "next": null}

	func target_watts(ftp: float) -> float:
		var c := current()
		if c["free"]:
			return -1.0
		return float(c["frac"]) * ftp * intensity

	func finished() -> bool:
		return elapsed >= total
