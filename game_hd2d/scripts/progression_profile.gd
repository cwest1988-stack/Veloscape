extends RefCounted

const PERFORMANCE_STATS_ENABLED := false

static func profile_path() -> String:
	return "user://progression-test.json" if OS.get_cmdline_user_args().has("--progression-test") else "user://progression.json"

static func load_profile() -> Dictionary:
	var current := {"version": 1, "balance": 0.0, "owned": ["basic"], "loadout": {"bike": "basic"}, "claims": {}}
	for suffix in ["", ".backup"]:
		var path: String = profile_path() + suffix
		if not FileAccess.file_exists(path):
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary and int(data.get("revision", 0)) >= int(current.get("revision", 0)):
			current = data
	return current

static func save_profile(data: Dictionary) -> bool:
	# Write the older slot so an interrupted write leaves the last completed save intact.
	var revision := int(load_profile().get("revision", 0)) + 1
	var path := profile_path() + (".backup" if revision % 2 == 1 else "")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var saved := data.duplicate()
	saved["revision"] = revision
	file.store_string(JSON.stringify(saved))
	file.flush()
	var error := file.get_error()
	file.close()
	return error == OK

static func catalog() -> Array:
	var entries: Array = []
	for path in ["res://progression/bikes.json", "res://progression/items.json"]:
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Array:
			entries.append_array(data)
	return entries

static func select_item(id: String) -> bool:
	var profile := load_profile()
	for item in catalog():
		if item.id != id:
			continue
		if id not in profile.owned:
			if not item.unlock_condition.is_empty() or profile.balance < item.price:
				return false
			profile.balance -= item.price
			profile.owned.append(id)
		profile.loadout[item.slot] = id
		if not save_profile(profile):
			return false
		apply_loadout()
		return true
	return false

static func apply_loadout() -> void:
	var profile := load_profile()
	for item in catalog():
		if profile.loadout.get(item.slot) == item.id:
			Settings.set(item.setting, item.appearance_id)

static func get_loadout_modifiers() -> Dictionary:
	return {"mass_delta_kg": 0.0, "aero_factor": 1.0, "handling_factor": 1.0}

static func challenges() -> Array:
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://progression/challenges.json"))
	return data if data is Array else []

static func award_challenges(profile: Dictionary, metrics: Dictionary) -> int:
	var date := Time.get_date_dict_from_system()
	var day := int(Time.get_unix_time_from_datetime_dict(date)) / 86400
	var monday := day - posmod(int(date.weekday) + 6, 7)
	var progress: Dictionary = profile.get("challenge_progress", {})
	var earned := 0
	for challenge in challenges():
		var period: Variant = {"once":"all", "daily":day, "weekly":monday}[challenge.period]
		var key := "%s:%s" % [challenge.id, period]
		if profile.claims.has(key):
			continue
		var value := float(metrics.get(challenge.metric, 0))
		if challenge.period != "once":
			value += float(progress.get(key, 0))
			progress[key] = minf(value, challenge.target)
		if value < float(challenge.target):
			continue
		profile.claims[key] = true
		earned += int(challenge.coins)
		var item: String = challenge.get("item", "")
		if not item.is_empty() and item not in profile.owned:
			profile.owned.append(item)
	profile["challenge_progress"] = progress
	return earned
