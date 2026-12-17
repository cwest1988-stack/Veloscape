extends RefCounted
## CHALLENGES: the journeys and how far along each the rider has got (owner, 9 Dec 2026: "CHALLENGES - Coast 2 Coast
## UK Route. whitehaven to sunderland. aim, be able to complete 100% of the route, i want to be able to jump on at any
## time and resume where i was previously on the route" ... "i dont want it split, i want to be able to stop whenever
## and it remebers how far along route i was").
##
## A journey is a long one-way route built as overlapping sections (builder/build_journey.py -> worlds/<id>/journey.json
## + sNN/ worlds), ridden as one road (journey.gd). Progress lives in user://challenges.json:
##   {"journeys": {<id>: {"d": m from the start where the rider last was, "best": furthest m ever, "total": m,
##                         "done": bool, "completed": unix time of the first finish, "rides": n, "updated": unix time}}}
## main.gd saves "d" every 10 s while riding a journey and when the ride ends (or the window closes). The QUESTS page
## shows each journey with RESUME / START OVER (menu.gd).
## Use with preload (no class_name).

const FILE := "user://challenges.json"
const END_MARGIN := 5.0          # m: "d" this close to the end counts as finished (a ride's finish puts d on the line)

static func load_all() -> Dictionary:
	var src := FILE if FileAccess.file_exists(FILE) else FILE + ".tmp"     # (a crash between remove and rename)
	if not FileAccess.file_exists(src):
		return {"journeys": {}}
	var d = JSON.parse_string(FileAccess.get_file_as_string(src))
	if typeof(d) != TYPE_DICTIONARY:
		return {"journeys": {}}
	if typeof(d.get("journeys")) != TYPE_DICTIONARY:
		d["journeys"] = {}
	return d

## Whole file through a .tmp, so a crash while writing never leaves half a file.
static func save_all(data: Dictionary) -> void:
	var tmp := FILE + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("Challenges: could not write %s" % tmp)
		return
	f.store_string(JSON.stringify(data, " "))
	f.close()
	# (Windows won't rename onto an existing file: the old one goes first, as checkpoint.gd does)
	var da := DirAccess.open("user://")
	if da != null:
		if da.file_exists(FILE.get_file()):
			da.remove(FILE.get_file())
		da.rename(tmp.get_file(), FILE.get_file())

static func progress(id: String) -> Dictionary:
	return (load_all()["journeys"] as Dictionary).get(id, {})

## Where the rider is on journey `id` now (m from its start). Returns true when this finishes the journey for the first
## time.
static func set_progress(id: String, d: float, total: float, new_ride := false) -> bool:
	var data := load_all()
	var js: Dictionary = data["journeys"]
	var e: Dictionary = js.get(id, {"d": 0.0, "best": 0.0, "total": total, "done": false, "rides": 0})
	var first_finish := false
	d = clampf(d, 0.0, total)
	if d >= total - END_MARGIN:
		d = total
		if not bool(e.get("done", false)):
			e["done"] = true
			e["completed"] = Time.get_unix_time_from_system()
			first_finish = true
	e["d"] = d
	e["best"] = maxf(float(e.get("best", 0.0)), d)
	e["total"] = total
	e["updated"] = Time.get_unix_time_from_system()
	if new_ride:
		e["rides"] = int(e.get("rides", 0)) + 1
	js[id] = e
	save_all(data)
	return first_finish

## Back to the start line (the badge and the furthest point stay).
static func start_over(id: String) -> void:
	var data := load_all()
	var js: Dictionary = data["journeys"]
	if js.has(id):
		(js[id] as Dictionary)["d"] = 0.0
		(js[id] as Dictionary)["updated"] = Time.get_unix_time_from_system()
		save_all(data)

## Every journey in the worlds folder: [{id, dir (the journey folder), info (its journey.json)}], by name.
static func journeys() -> Array:
	var out: Array = []
	var root := Settings.worlds_dir()
	var da := DirAccess.open(root)
	if da == null:
		return out
	da.list_dir_begin()
	var f := da.get_next()
	while f != "":
		if da.current_is_dir() and not f.begins_with("."):
			var jp := root.path_join(f).path_join("journey.json")
			if FileAccess.file_exists(jp):
				var j = JSON.parse_string(FileAccess.get_file_as_string(jp))
				if typeof(j) == TYPE_DICTIONARY and not (j.get("sections", []) as Array).is_empty():
					out.append({"id": str(j.get("id", f)), "dir": root.path_join(f), "info": j})
		f = da.get_next()
	da.list_dir_end()
	out.sort_custom(func(a, b): return str(a["info"].get("name", "")) < str(b["info"].get("name", "")))
	return out

## The section that owns journey distance d and the route distance there: {"dir": section folder, "s": m, "index": k}.
static func section_at(jdir: String, info: Dictionary, d: float) -> Dictionary:
	var secs: Array = info.get("sections", [])
	if secs.is_empty():
		return {}
	d = clampf(d, 0.0, float(info.get("total", d)))
	var k := secs.size() - 1
	for i in secs.size():
		if d < float(secs[i].get("d1", 0.0)):
			k = i
			break
	var sec: Dictionary = secs[k]
	var own: Array = sec.get("own", [0.0, 0.0])
	var s := float(own[0]) + (d - float(sec.get("d0", 0.0)))
	return {"dir": jdir.path_join(str(sec.get("dir", ""))), "s": s, "index": k}
