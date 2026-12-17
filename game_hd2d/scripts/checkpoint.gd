extends RefCounted
## Crash recovery: where a ride had got to, kept on disk while it is being ridden.
## Use via preload("res://scripts/checkpoint.gd").
##
## Two files in the game's user folder:
##   ride_checkpoint.json         the ride's state (route, position, distance, lap, clock, workout,
##                                recorder totals), rewritten whole every EVERY seconds through a
##                                temporary file, so a crash mid-write leaves the previous one;
##   ride_checkpoint_samples.csv  the recorder's 1 Hz samples, appended to (never rewritten: a three
##                                hour ride is 10,800 lines).
## main.gd writes them during a ride and removes them when the ride is saved, discarded or closed
## properly. Files still there when the game starts mean it didn't end properly: the menu then
## offers to resume, to save what was recorded, or to discard it.

const STATE := "user://ride_checkpoint.json"
const SAMPLES := "user://ride_checkpoint_samples.csv"
const EVERY := 10.0          # s of riding between checkpoints
const MIN_SAMPLES := 30      # fewer than this isn't worth offering back (as for saving a ride)

static func clear() -> void:
	for p in [STATE, STATE + ".tmp", SAMPLES]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))

static func exists() -> bool:
	return FileAccess.file_exists(STATE) or FileAccess.file_exists(STATE + ".tmp")

## Write the state and add the samples recorded since the last call.
static func write(state: Dictionary, new_samples: Array) -> void:
	if not new_samples.is_empty():
		var f := FileAccess.open(SAMPLES, FileAccess.READ_WRITE) if FileAccess.file_exists(SAMPLES) else FileAccess.open(SAMPLES, FileAccess.WRITE)
		if f:
			f.seek_end()
			for smp in new_samples:
				f.store_line("%.2f,%.7f,%.7f,%.2f,%.1f,%.3f,%.1f,%.1f,%.1f" % [float(smp[0]), float(smp[1]), float(smp[2]),
					float(smp[3]), float(smp[4]), float(smp[5]), float(smp[6]), float(smp[7]), float(smp[8])])
			f.close()
	var tmp := FileAccess.open(STATE + ".tmp", FileAccess.WRITE)
	if tmp == null:
		return
	tmp.store_string(JSON.stringify(state))
	tmp.close()
	# Swap it in. (Windows won't rename onto an existing file, so the old one goes first; if the
	# crash lands between the two steps, read() finds the temporary file.)
	var dir := DirAccess.open("user://")
	if dir:
		if dir.file_exists("ride_checkpoint.json"):
			dir.remove("ride_checkpoint.json")
		dir.rename("ride_checkpoint.json.tmp", "ride_checkpoint.json")

## The ride left on disk: its state plus "samples" ([t, lat, lon, ele, dist, speed, power, cadence,
## hr] each), or {} when there is none or it can't be read.
static func read() -> Dictionary:
	var src := STATE if FileAccess.file_exists(STATE) else STATE + ".tmp"
	if not FileAccess.file_exists(src):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(src))
	if typeof(data) != TYPE_DICTIONARY or not data.has("world") or not data.has("s"):
		return {}
	var samples: Array = []
	if FileAccess.file_exists(SAMPLES):
		for line in FileAccess.get_file_as_string(SAMPLES).split("\n", false):
			var parts := line.strip_edges().split(",")
			if parts.size() != 9:
				continue   # a line cut short by the crash
			var smp: Array = []
			for q in parts:
				smp.append(float(q))
			samples.append(smp)
	data["samples"] = samples
	return data
